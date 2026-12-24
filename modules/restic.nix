# N100 Hetzner Restic backup
#
# The N100 backup configuration is in `modules/restic.nix` and is imported by
# `hosts/N100/configuration.nix`. It is deliberately disabled until the Storage
# Box account and encrypted credentials have been provisioned.
#
# Because this is a Git flake, make the new file visible to Nix before
# evaluating or rebuilding:
#
# ```sh
# git add -N modules/restic.nix
# ```
#
# The job backs up:
#
# - The current `data` ZFS dataset through a temporary, read-only snapshot.
# - `/home/git`
# - `/home/filipe/onedrive`
# - `/home/filipe/dotfiles`
#
# Sanoid remains responsible for local ZFS history. Its current policy retains
# one weekly, monthly, and yearly snapshot, with no hourly or daily snapshots.
# The Restic job creates its own `data@restic-upload-tmp` snapshot before each
# daily backup and removes it afterward. Keep this snapshot name reserved for
# Restic.
#
# Restic encrypts data before sending it over SFTP. Its repository is under the
# Storage Box sub-account home directory. The job runs daily, initializes the
# repository if needed, limits SFTP to five connections, and prunes according to
# the retention policy below.
#
# ## One-time Hetzner setup
#
# 1. Create a dedicated Storage Box sub-account for the N100.
# 2. Enable SSH support and external reachability for the Storage Box.
# 3. Enable automatic Storage Box snapshots in Hetzner Console. Start with seven
#    daily snapshots and monitor box usage; snapshots use Storage Box capacity.
# 4. Enable 2FA on the Hetzner account.
# 5. Generate a dedicated SSH key and a Restic repository password on a trusted
#    machine:
#
#    ```sh
#    umask 077
#    ssh-keygen -t ed25519 -N '' -f /tmp/hetzner-restic-key -C N100-hetzner-restic
#    openssl rand -base64 32 > /tmp/hetzner-restic-password
#    ```
#
# 6. Add only `/tmp/hetzner-restic-key.pub` to the Hetzner sub-account. Do not
#    upload or commit the private key.
# 7. Encrypt the private key and password into this repository using agenix:
#
#    ```sh
#    nix run github:ryantm/agenix -- -e secrets/hetzner-restic-key.age
#    nix run github:ryantm/agenix -- -e secrets/hetzner-restic-password.age
#    ```
#
#    Paste the contents of the corresponding temporary file into each editor
#    session. `secrets/secrets.nix` grants both secrets to all current NixOS
#    machine recipients (`north`, `T490`, and `N100`). Keep the Restic password
#    in an independent password manager as well, and securely remove the
#    temporary plaintext files after encrypting them. Since this is a Git flake,
#    make the new encrypted files visible to Nix before evaluating the system:
#
#    ```sh
#    git add -N secrets/hetzner-restic-key.age secrets/hetzner-restic-password.age
#    ```
#
#    The `.age` files are ciphertext and are intended to be committed.
# 8. Get the Storage Box host key with `ssh-keyscan -p 23 <hostname>`, then
#    verify its SHA256 fingerprint against Hetzner's published Storage Box
#    fingerprints before using it. Put the full verified public key in
#    `storageBox.hostKey` in `modules/restic.nix`.
#
# ## Enable and verify
#
# Set the following values in `modules/restic.nix`:
#
# ```nix
# storageBox = {
#   enable = true;
#   user = "<sub-account-username>";
#   host = "<sub-account-hostname>";
#   hostKey = "<verified ssh-ed25519 public key>";
# };
# ```
#
# `repositoryPath` defaults to `n100-restic`, relative to the sub-account home.
# Then build and activate the N100 configuration. To run the initial backup
# immediately instead of waiting for the timer:
#
# ```sh
# sudo systemctl start restic-backups-hetzner.service
# sudo journalctl -fu restic-backups-hetzner.service
# ```
#
# The NixOS Restic module also provides `restic-hetzner`, which uses the job's
# repository and password settings. After the first successful backup, verify
# the snapshot list and restore a few files to a separate test directory. For
# recovery, decrypt the agenix secrets on any recipient machine, then use the
# Restic repository and the same SSH endpoint/key.
#
# The BX21 has 5 TB of capacity. The current source set is about 3 TB, so check
# Storage Box usage after the initial backup and periodically thereafter.
# Restic history does not require a full copy per retained snapshot, but changed
# data and Hetzner's own snapshots consume capacity.

{
  config,
  inputs,
  lib,
  pkgs,
  dataPool,
  ...
}:
let
  storageBox = {
    enable = false;
    user = null;
    host = null;
    hostKey = null;
    repositoryPath = "n100-restic";
  };
  snapshotName = "restic-upload-tmp";
  keySecretFile = "${inputs.self.outPath}/secrets/hetzner-restic-key.age";
  passwordSecretFile = "${inputs.self.outPath}/secrets/hetzner-restic-password.age";
in
if storageBox.enable then
  {
    assertions = [
      {
        assertion = storageBox.user != null && storageBox.user != "";
        message = "Set storageBox.user in modules/restic.nix before enabling Hetzner Restic backups.";
      }
      {
        assertion = storageBox.host != null && storageBox.host != "";
        message = "Set storageBox.host in modules/restic.nix before enabling Hetzner Restic backups.";
      }
      {
        assertion = storageBox.hostKey != null && storageBox.hostKey != "";
        message = "Set storageBox.hostKey in modules/restic.nix to a host key verified against Hetzner's published fingerprint.";
      }
      {
        assertion = !lib.hasPrefix "/" storageBox.repositoryPath;
        message = "storageBox.repositoryPath in modules/restic.nix must be relative to the Storage Box home directory.";
      }
      {
        assertion = builtins.pathExists keySecretFile;
        message = "Missing secrets/hetzner-restic-key.age; see the setup instructions in modules/restic.nix.";
      }
      {
        assertion = builtins.pathExists passwordSecretFile;
        message = "Missing secrets/hetzner-restic-password.age; see the setup instructions in modules/restic.nix.";
      }
    ];

    age.secrets.hetzner-restic-key = {
      file = keySecretFile;
      mode = "0400";
      owner = "root";
    };

    age.secrets.hetzner-restic-password = {
      file = passwordSecretFile;
      mode = "0400";
      owner = "root";
    };

    programs.ssh.knownHosts.hetzner-storagebox = {
      hostNames = [ "[${storageBox.host}]:23" ];
      publicKey = storageBox.hostKey;
    };

    services.restic.backups.hetzner = {
      user = "root";
      repository = "sftp://${storageBox.user}@${storageBox.host}:23/${storageBox.repositoryPath}";
      passwordFile = config.age.secrets.hetzner-restic-password.path;

      paths = [
        "${dataPool.location}/.zfs/snapshot/${snapshotName}"
        "/home/git"
        "/home/filipe/onedrive"
        "/home/filipe/dotfiles"
      ];

      extraOptions = [
        "sftp.command='ssh -p 23 -i ${config.age.secrets.hetzner-restic-key.path} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -s ${storageBox.user}@${storageBox.host} sftp'"
        "sftp.connections=5"
      ];

      initialize = true;

      backupPrepareCommand = ''
        ${pkgs.zfs}/bin/zfs destroy -r ${dataPool.name}@${snapshotName} 2>/dev/null || true
        ${pkgs.zfs}/bin/zfs snapshot -r ${dataPool.name}@${snapshotName}
      '';

      backupCleanupCommand = ''
        ${pkgs.zfs}/bin/zfs destroy -r ${dataPool.name}@${snapshotName} 2>/dev/null || true
      '';

      timerConfig = {
        OnCalendar = "03:15";
        RandomizedDelaySec = "15m";
        Persistent = true;
      };

      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
        "--keep-yearly 2"
      ];
    };
  }
else
  { }
