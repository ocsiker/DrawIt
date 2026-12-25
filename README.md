# DrawIt

Draw lines, boxes, arrows and ellipses in Neovim by moving the cursor.

```
┌────────┐         ┌─────┐
│ client ├────────>│ API │
└────────┘         └─────┘
```

This is a Lua rewrite of Charles E. Campbell's
[DrawIt](http://www.vim.org/scripts/script.php?script_id=40) for Neovim 0.10+.
It has no dependencies.

## Install

With LazyVim or lazy.nvim, create `lua/plugins/drawit.lua`:

```lua
return {
  "ocsiker/DrawIt",
  cmd = { "DrawIt", "DIstart", "DIstop", "DInrml", "DIsngl", "DIdbl" },
  keys = {
    { "<leader>uo", "<cmd>DrawIt toggle<cr>", desc = "Toggle DrawIt" },
  },
  opts = {
    mode = "single", -- "ascii" (default), "single" or "double"
  },
}
```

The plugin defines no global mappings. The keys below exist only while DrawIt is
on, only in that buffer, and show up in which-key. Mappings they replace, such
as `H`, `L` and `K` in LazyVim, come back when you stop.

## Keys

`<localleader>` is `\` in LazyVim and in Neovim's defaults.

| Key | Action |
| --- | --- |
| `H` `J` `K` `L` or arrows | draw; takes a count, so `10L` draws 10 cells |
| `Q` `E` `A` `D` | draw diagonally: up-left, up-right, down-left, down-right |
| `<S-arrows>` | move without drawing |
| `<` `>` `^` `v` | put an arrowhead |
| `<localleader>` + `<` `>` `^` `v` | put a fat arrowhead (`▶`, or `\|>` in ascii mode) |
| `<BS>` | toggle erasing |
| `<localleader>f` | fill the closed area around the cursor |
| `<localleader>c` | add blank lines below |
| `<localleader>p{reg}` | put a register over the drawing, blanks are transparent |
| `<localleader>r{reg}` | same, but blanks replace what is below them |
| `<localleader>q` | stop |

Select with `<C-v>` or by dragging the mouse, then:

| Key | Action |
| --- | --- |
| `<localleader>b` | box |
| `<localleader>l` | line |
| `<localleader>a` | arrow, pointing at the cursor |
| `<localleader>e` | ellipse |

Mouse: ctrl-drag moves the selected block. Shift-drag paints with the brush, which
is register `a` unless you choose another one with `:SetBrush b`.

## Commands

| Command | Action |
| --- | --- |
| `:DrawIt [mode]`, `:DIstart [mode]` | start, or change the mode |
| `:DrawIt!`, `:DrawIt stop`, `:DIstop` | stop |
| `:DrawIt toggle` | start or stop |
| `:DrawIt erase` | toggle erasing |
| `:DInrml` `:DIsngl` `:DIdbl` | draw with ascii, single or double lines |
| `:[range]SetBrush {reg}` | set the brush; with a range, yank the selection into it |

## Options

`opts` can hold any of the options in
[`lua/drawit/config.lua`](lua/drawit/config.lua), where the defaults are listed
with comments. For example:

```lua
opts = {
  insert_mode = true,         -- arrow keys also draw in insert mode
  chars = { ellipse = "o" },
  keymaps = {
    toggle_erase = "X",
    draw_left = "<Left>",     -- leave H alone
    arrow_down = false,       -- leave v alone
  },
}
```

To show the state in lualine (`vim.g.DrawItState` still works too):

```lua
{
  "nvim-lualine/lualine.nvim",
  opts = function(_, opts)
    table.insert(opts.sections.lualine_x, 1, function()
      return package.loaded.drawit and require("drawit").status() or ""
    end)
  end,
}
```

## Coming from the Vim script version

- Vim is no longer supported.
- Keys that were on `<leader>` are on `<localleader>`, because `<leader>` is
  space in LazyVim and its groups use the same letters. Box is `b` again.
- Erasing is toggled with `<BS>` instead of `<Space>`, which is the leader.
- `g:drawit_mode`, `g:drawit_insertmode` and `SetDrawIt()` are replaced by the
  options `mode`, `insert_mode` and `chars`.
- `'textwidth'` is no longer set to 72 when you stop.
- Boxes and straight lines join the lines they meet instead of overwriting them.
- Fill replaces only the character under the cursor, so text inside the area
  is kept, and it refuses to fill an area that is not closed.
- There is no `\s` (pad with blanks), `:Canvas` or gVim menu. Drawing works past
  the end of a line without padding.

## Tests

```sh
nvim --clean --headless -l tests/run.lua
```

## License

DrawIt's own permissive license, see [LICENSE](LICENSE).
