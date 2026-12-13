# # N100 Hetzner Restic backup
#
# The N100 backup module is in `profiles/hetzner-restic.nix` and is imported by
# `hosts/N100/configuration.nix`. It is deliberately disabled until the Storage
# Box account and encrypted credentials have been provisioned.
#
# Because this is a Git flake, make the new module visible to Nix before
# evaluating or rebuilding:
#
# ```sh
# git add -N profiles/hetzner-restic.nix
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
# the retention policy in the NixOS module.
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
#    `modules.hetznerRestic.storageBoxHostKey`.
#
# ## Enable and verify
#
# Set the following in `hosts/N100/configuration.nix`:
#
# ```nix
# modules.hetznerRestic = {
#   enable = true;
#   storageBoxUser = "<sub-account-username>";
#   storageBoxHost = "<sub-account-hostname>";
#   storageBoxHostKey = "<verified ssh-ed25519 public key>";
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
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;

  cfg = config.modules.hetznerRestic;
  snapshotName = "restic-upload-tmp";
  keySecretFile = "${inputs.self.outPath}/secrets/hetzner-restic-key.age";
  passwordSecretFile = "${inputs.self.outPath}/secrets/hetzner-restic-password.age";
in
{
  options.modules.hetznerRestic = {
    enable = mkEnableOption "encrypted Restic backups to a Hetzner Storage Box";

    storageBoxUser = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Hetzner Storage Box sub-account username.";
    };

    storageBoxHost = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Hetzner Storage Box sub-account hostname.";
    };

    storageBoxHostKey = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Verified OpenSSH host public key for the Storage Box, in known_hosts
        format (for example: ssh-ed25519 AAAA...).
      '';
    };

    repositoryPath = mkOption {
      type = types.str;
      default = "n100-restic";
      description = "Repository path relative to the Storage Box sub-account home.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.storageBoxUser != null && cfg.storageBoxUser != "";
        message = "Set modules.hetznerRestic.storageBoxUser before enabling Hetzner Restic backups.";
      }
      {
        assertion = cfg.storageBoxHost != null && cfg.storageBoxHost != "";
        message = "Set modules.hetznerRestic.storageBoxHost before enabling Hetzner Restic backups.";
      }
      {
        assertion = cfg.storageBoxHostKey != null && cfg.storageBoxHostKey != "";
        message = "Set modules.hetznerRestic.storageBoxHostKey to a host key verified against Hetzner's published fingerprint.";
      }
      {
        assertion = !lib.hasPrefix "/" cfg.repositoryPath;
        message = "modules.hetznerRestic.repositoryPath must be relative to the Storage Box home directory.";
      }
      {
        assertion = builtins.pathExists keySecretFile;
        message = "Missing secrets/hetzner-restic-key.age; see docs/hetzner-restic.md.";
      }
      {
        assertion = builtins.pathExists passwordSecretFile;
        message = "Missing secrets/hetzner-restic-password.age; see docs/hetzner-restic.md.";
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
      hostNames = [ "[${cfg.storageBoxHost}]:23" ];
      publicKey = cfg.storageBoxHostKey;
    };

    services.restic.backups.hetzner = {
      user = "root";
      repository = "sftp://${cfg.storageBoxUser}@${cfg.storageBoxHost}:23/${cfg.repositoryPath}";
      passwordFile = config.age.secrets.hetzner-restic-password.path;

      paths = [
        "${dataPool.location}/.zfs/snapshot/${snapshotName}"
        "/home/git"
        "/home/filipe/onedrive"
        "/home/filipe/dotfiles"
      ];

      extraOptions = [
        "sftp.command='ssh -p 23 -i ${config.age.secrets.hetzner-restic-key.path} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -s ${cfg.storageBoxUser}@${cfg.storageBoxHost} sftp'"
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
  };
}
