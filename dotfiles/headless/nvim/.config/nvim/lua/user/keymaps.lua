-- Edit vim configuration file
vim.keymap.set("n", "<Leader>v", "<Cmd>edit $HOME/.vim/vimrc<CR>", {})

-- With multicursors, disable them
vim.keymap.set("n", "<Esc>", function()
    local mc_ns = vim.api.nvim_create_namespace("nvim.multicursor")
    vim.api.nvim_buf_clear_namespace(0, mc_ns, 0, -1)
end)
