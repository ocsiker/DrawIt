# DrawIt

Draw lines, boxes, arrows and ellipses in Neovim by moving the cursor.

```
┌──────┐    ┌──────┐
│      ├───>│      │
└──────┘    └──────┘
```

This is a Lua rewrite of Charles E. Campbell's
[DrawIt](http://www.vim.org/scripts/script.php?script_id=40). It needs Neovim
0.10 or later and nothing else.

## Install

With LazyVim or lazy.nvim, create `lua/plugins/drawit.lua`:

```lua
return {
  "ocsiker/DrawIt",
  event = "VeryLazy",
  opts = {
    toggle_key = "<leader>uo",
    mode = "ascii", -- line style: "ascii" (default), "single" or "double"
  },
}
```

In LazyVim, `<leader>u` then shows "Enable DrawIt" or "Disable DrawIt" depending on
the state of the current buffer, and a notification tells you about each change.

If DrawIt starts with "single lines" and you want `+--+`, your config still has
`mode = "single"`, which older versions of this page suggested. Change it to `"ascii"`.

## Quick start

1. Press `<leader>uo` to start.
2. Draw a line with `H` `J` `K` `L` or the arrow keys. `10L` draws 10 cells.
3. Draw a box: press `<C-v>`, select an area, then press `\b`.
4. Put a box around text you already have: move onto it and press `\s`.
   For a box with a title, press `\S` on blank space and type `User | id | name`.
   For a condition in a flowchart, press `\i` and type the question.
5. Erase a line: move onto it and press `\x`.
6. Connect two boxes: in one of them press `\a`, then the letter shown on the other.
7. Forgot a key? `\?` lists them all.
8. Press `<leader>uo` again to stop.

## Lines and arrows

To connect two boxes, move into the first one and press `\a` for an arrow or `\l` for
a line without an arrowhead. Every other box on the screen gets a letter; type the one
to go to. The line finds its way around text and other boxes, and the cursor stays, so
you can connect the box to several others. Outside a box, you choose both by letter.

```
+-----+  +-----+  +-----+
| abc |  | mid |  | def |
+--+--+  +-----+  +-----+
   |                 ^
   +-----------------+
```

### Text on a line

Press `\t` on a line to write at both ends and in the middle, as for relations in a
database. Type `start | middle | end`, for example `1 | has | N`:

```
+------+ 1    has    N +-------+
| User +-------------->| Order |
+------+               +-------+
```

`1 | N` writes only at the ends, `has` only in the middle. The start is where the arrow
comes from. The boxes move apart if the line is too short. Press `\t` again to change
the text, or clear it to remove it. Right after `\a` or `\l` you do not have to move:
`\t` takes the new line. Anywhere else, you choose a line by letter.

Plugins for typing Vietnamese, such as vietnamese.nvim, work in the input window too.

`\T` hides the text on all lines, to see only the shape of a diagram, and shows it again.
It stays in the file. It is also shown again when you press `\t` or stop DrawIt.

### Moving the end of a line

Press `\e` on a line to choose where it starts or ends on its box. `h` `j` `k` `l` move
the end that is closer to the cursor along the sides and around the corners, `<Tab>`
takes the other end, `<CR>` is done and `<Esc>` cancels:

```
+------+           +-------+              +------+           +-------+
| User +---------->| Order |   \ejhhh     | User |         +>| Order |
+------+           +-------+              +--+---+         | +-------+
                                             |             |
                                             +-------------+
```

The line finds its way again and keeps its arrowheads and text. A place where another
line starts is skipped. Right after `\a` or `\l`, `\e` takes the new line.

### Lines between two places

To draw a line anywhere else, select where it goes:

Select from the start to the end with `<C-v>`, then press `\a` for an arrow or `\l`
for a line without an arrowhead. They go down (or up) first and then sideways:

```
+-------+                           +-------+
| cat   ||                          | cat   |-
+-------+|                          +-------+ \-
         |                                      \
         |                                       \
         |       +--------+                       \- +--------+
         +------>| buffalo|                         >| buffalo|
                 +--------+                          +--------+
    \a  elbow                           \A  direct
```

If the selection starts or ends on the side of a frame, the line leaves or enters it
at a right angle. `\A` and `\L` draw a direct, sloped line instead. To make that the
usual way, set `connectors = "direct"`; `\A` and `\L` then draw elbows.

## Boxes around text

`\s` finds the text at the cursor, up to the next line, gap or blank row, and
adds rows and blanks where the box needs room:

```
                          ┌────────────┐
web server                │ web server │
nginx           \s  →     │ nginx      │
                          └────────────┘
```

Select something first to choose what goes in the box, such as one word of a
sentence. If the text is already in a frame that is too tight, that frame gets
wider and taller.

### Boxes with a title

`\S` makes a box with a title, such as a table of a database. On blank space it asks for
the title and the rows, for example `User | id | name`:

```
+------+
| User |
+------+
| id   |
| name |
+------+
```

On text it draws the box around it, with the first row as the title. In a box, it
adds the line below the first row. The other keys treat it as one box: `\a` connects
it, `\m` moves it, `\d` erases it, and `o` adds a row. A line that you draw across a box
yourself, from side to side, works the same way.

`\k` marks the row at the cursor as a foreign key and `\K` as a primary key. Pressing the
key again removes the mark, and a row can have both. The box gets wider if it has to:

```
+---------+                +------------+
| Order   |                | Order      |
+---------+                +------------+
| id      |   \K, \k  →   | id PK      |
| user_id |                | user_id FK |
+---------+                +------------+
```

`\=` lines up the rows below the title: names, types, and `PK` or `FK`. Write a row as
`name type`, and press `\=` again after you change one:

```
+----------------+           +--------------------+
| Order          |           | Order              |
+----------------+           +--------------------+
| id int PK      |   \=  →   | id      int     PK |
| user_id int FK |           | user_id int     FK |
| note varchar   |           | note    varchar    |
+----------------+           +--------------------+
```

### Conditions

`\i` ("if") makes a box for a condition in a flowchart, with `<?>` in its upper side. On
blank space it asks for the text, and on text it draws the box around it. In a box, it adds
the mark or removes it:

```
+-----------+          +----<?>----+
| In stock? |   \i  →  | In stock? |
+-----------+          +-----------+
```

It is a box like any other: all keys that connect, move, erase, widen or repair boxes work on
it, and `\t` writes `Yes` or `No` on the lines that leave it. The mark stays in the middle when
the box gets wider, and moves aside for a line that ends there. While DrawIt is on it has the
color of the highlight group `DrawItCondition`.

### Relations between tables

`\R` on the row of a foreign key connects it to a primary key. Every box with a `PK` gets
a letter; type the one to go to. The line runs from that row to the row of the key, and
the boxes move apart if there is not enough room:

```
+----------+    +---------+            +------------+         +---------+
| Order    |    | User    |            | Order      |         | User    |
+----------+    +---------+            +------------+         +---------+
| id PK    |    | id PK   |   \Ra  →   | id PK      |    +-||-+ id PK   |
| user_id  |    | name    |            | user_id FK +->o-+    | name    |
+----------+    +---------+            +------------+         +---------+
```

The symbols at the ends ("crow's foot") say how many there can be: here, each order has
one user, and a user has any number of orders. That is what a new relation starts with,
and the row gets its `FK` if it has none. Press `\R` on the same row or on the line to
change it, for example to `1..N | 0..1`:

| Type | At a box to the right | Means |
| --- | --- | --- |
| `1` | `-\|\|-` | exactly one |
| `0..1` | `-o\|-` | one or none |
| `1..N` | `-\|<-` | one or more |
| `0..N` or `N` | `-o<-` | any number |

`1 | N` works on a line from `\a` or `\l` too, and an empty answer removes the symbols.
On a line that goes up or down, `|` becomes `-` and `<` becomes `^` or `v`.

The other keys treat the symbols as a part of the line: `\m` moves a table and its
relations stay at their rows, `\e` moves an end, `\t` adds text and `\x` erases the line.
If both sides of the `PK` row are taken, the line goes to the title of the table, or to its
top or bottom. A foreign key can also refer to its own table; that box has the last letter.

## Colors

Press `\C` in a box and then the letter of a color:

| Key | Color | | Key | Color |
| --- | --- | --- | --- | --- |
| `r` | red | | `b` | blue |
| `o` | orange | | `p` | purple |
| `y` | yellow | | `c` | cyan |
| `g` | green | | `x` | none |

The small letter colors the sides, the capital one fills the box: `\Cb` makes the sides
blue, `\CB` the background, and a box can have both. On a line or on its text, `\C` colors
the text of that line.

Colors follow a box when you move it, type in it or add rows, and stay visible when DrawIt is
off. A text file cannot hold colors, so they are kept in `stdpath("state")/drawit` on your
computer and come back when you open the file again. They do not go along when you copy or
rename the file, or push it to GitHub. `u` does not undo a color; use `\Cx`.

The highlight groups are `DrawItRed` and `DrawItRedFill`, and so on. To change one:

```lua
vim.api.nvim_set_hl(0, "DrawItBlueFill", { bg = "#1d3b6f" })
```

## Adding rows

While DrawIt is on, `o`, `O` and `<CR>` continue the lines and frames that cross the
new row, and `<CR>` takes the text after the cursor along. The sides of the frame move
while you type and go back into place when you leave insert mode. Where nothing crosses the row, these keys work as always.

## Jumping

`\\` works like `s` of flash.nvim, but for the drawing: every box and line on the
screen gets a letter, the closest to the cursor first. Type the letter to go there, or
`<Esc>` to cancel. `s` itself still searches for text. To use `s` for boxes and lines
instead while DrawIt is on, set `keymaps = { jump = "s" }`.

## Repairing

Editing text in a frame pushes or pulls its sides. DrawIt puts them back in their
columns, or widens the drawing if the text needs the room: when you leave insert mode,
and right after commands such as `x`, `dw`, `p` or `:s`. `C` and `d$` in a frame keep
its side, and `<CR>` moves the text after the cursor to a new row in the frame.

Only the frame you edit gets wider, with the frames around it. Frames to its right move
aside with what is joined to them, and cells of one table column stay equally wide. Set `auto_align = false` to turn this off.

For a drawing that is already damaged, put the cursor on it and press `\j`:

```
+--  --+                    +----------+
| abcdefgh   |  -           | abcdefgh |
| cd   |     ||             | cd       |
                    \j →    |          |
| ef   |                    | ef       |
+------+                    +----------+
```

It moves sides back, closes gaps in lines and borders, adds missing corners, and
removes a single `-`, `|` or `||` that is joined to nothing. Characters next to text
are kept, since they may belong to it, as in `- item` or `a | b`. If the result is not
what you meant, `u` undoes it.

## Moving a frame

Put the cursor inside a frame or on its border and press `\m`. Then `h` `j` `k` `l`
(or `H` `J` `K` `L`, or the arrow keys, all with a count) move the frame and
everything in it. `<CR>` puts it down, `<Esc>` puts it back.

```
┌────┐ text                      text
│ hi │ stays     \m3J →          stays
└────┘ here                      here
                          ┌────┐
                          │ hi │
                          └────┘
```

What the frame passes over is kept; what it lands on is covered.

Lines that lead to the frame follow it, with their arrowheads and the text on them,
and find a new way around other frames:

```
+---+  1  N  +---+              +---+
| a +------->| b |     \m3j     | a |
+---+        +---+              +-+-+
                                  | 1      N +---+
                                  +--------->| b |
                                             +---+
```

If there is no way to the new place, a line stays where it was.

Sloped lines, such as those drawn with `Q` `E` `A` `D` in insert mode, follow too, up to
their next bend. Any closed shape made of them moves like a frame:

```
+---+                          +---+
| a |                          | a |
+---+                          +---+
     \                              --
      \               \m4l →         \--
       \                                \-
        +---+                             +---+
        | b |                             | b |
        +---+                             +---+
```

To move several frames, select them first and then press `\m`.

## Erasing

| Key | Erases |
| --- | --- |
| `\x` | the line under the cursor, around corners, up to where it meets other lines |
| `\X` | everything connected to it |
| `\d` | the box at the cursor and what is in it; lines that lead to it stay |
| `\D` | only the sides of the box; text and lines stay |
| `\x` on a selection | all lines in the selection; text stays |
| `<BS>` | toggles erase mode, where the drawing keys leave blanks |

```
┌───┐   ┌───┐                   ┌───┐   ┌───┐
│ a ├──>│ b │   \x on arrow →   │ a │   │ b │
└───┘   └───┘                   └───┘   └───┘

┌───┐   ┌───┐                   ┌───┐
│ a ├──>│ b │   \d on b →       │ a ├──>
└───┘   └───┘                   └───┘
```

## Line styles

| Style | Command | Looks like |
| --- | --- | --- |
| `ascii` (default) | `:DInrml` | `+--+` |
| `single` | `:DIsngl` | `┌──┐` |
| `double` | `:DIdbl` | `╔══╗` |

```
ascii                   single                  double
+------+    +------+    ┌──────┐    ┌──────┐    ╔══════╗    ╔══════╗
|      +--->|      |    │      ├───>│      │    ║      ╠═══>║      ║
+------+    +------+    └──────┘    └──────┘    ╚══════╝    ╚══════╝
```

`mode` in `opts` sets the style DrawIt starts with. The commands change it at any
time, also in the middle of a drawing, and start DrawIt if it is off. Lines of
different styles join:

```
────════╗
        ║
        ║
```

To switch with a key, add your own to the spec above:

```lua
keys = {
  { "<leader>u1", "<cmd>DInrml<cr>", desc = "DrawIt: ascii lines" },
  { "<leader>u2", "<cmd>DIsngl<cr>", desc = "DrawIt: single lines" },
  { "<leader>u3", "<cmd>DIdbl<cr>", desc = "DrawIt: double lines" },
},
```

You can also choose the characters of the `ascii` style:

```lua
opts = {
  mode = "ascii",
  chars = { horizontal = "=", vertical = "!", cross = "#" },
}
```

## Keys

These keys exist only while DrawIt is on, only in that buffer, and show up in
which-key. Mappings they replace, such as `H`, `L` and `K` in LazyVim, come back
when you stop. `<localleader>` is `\` in LazyVim and in
Neovim's defaults; if you changed it, use your key instead of `\`.

| Key | Action |
| --- | --- |
| `H` `J` `K` `L` or arrows | draw; takes a count, so `10L` draws 10 cells |
| `<S-arrows>` | move without drawing |
| `<` `>` `^` `v` | put an arrowhead |
| `<localleader>` + `<` `>` `^` `v` | put a fat arrowhead (`▶`, or `\|>` in ascii mode) |
| `<localleader>x` | erase the line under the cursor |
| `<localleader>X` | erase everything connected to it |
| `<localleader>d` | erase the box at the cursor, but not the lines that lead to it |
| `<localleader>D` | erase only the sides of the box |
| `<BS>` | toggle erase mode |
| `<localleader>a` `<localleader>l` | arrow or line from the box at the cursor to another one |
| `<localleader>A` `<localleader>L` | same, sloped |
| `<localleader>t` | text at the ends and in the middle of a line |
| `<localleader>T` | hide or show the text on all lines |
| `<localleader>C` + letter | color of the box at the cursor, or of the text on the line there |
| `<localleader>e` | move the start or end of a line along its box |
| `<localleader>s` | box around the text at the cursor |
| `<localleader>S` | box with a title: new, from the text or from the box at the cursor |
| `<localleader>i` | box for a condition, with `<?>`; in a box, add or remove the mark |
| `<localleader>k` | mark the row at the cursor as a foreign key (`FK`), or remove the mark |
| `<localleader>K` | same for a primary key (`PK`) |
| `<localleader>R` | connect a foreign key to a primary key, or change the relation |
| `<localleader>=` | line up names, types and keys in the box at the cursor |
| `<localleader>m` | move the frame around the cursor |
| `<localleader>f` | fill the closed area around the cursor |
| `o` `O` | add a row below or above; lines that cross it are continued |
| `<localleader>j` | repair the drawing at the cursor |
| `<localleader>c` | add blank lines below; lines and frames that cross them are continued |
| `<localleader>p{reg}` | put a register over the drawing, blanks are transparent |
| `<localleader>r{reg}` | same, but blanks replace what is below them |
| `<localleader><localleader>` | show a letter on every box and line on the screen; type it to go there |
| `]]` `[[` | go to the next or previous box; takes a count |
| `]l` `[l` | go to the next or previous line between boxes; takes a count |
| `<localleader>?` | list all keys |
| `<localleader>q` | stop |

In insert mode, these keys draw diagonally:

| Key | Draws |
| --- | --- |
| `Q` `E` | up and to the left, up and to the right |
| `A` `D` | down and to the left, down and to the right |

They draw on blank space and go on from a slope. Next to text, at most one blank away,
and in a box they are letters as always, so you can type `Order Date` or `ID`. A frame
around other boxes counts as blank space. To start a word with one of them on blank
space, press `<C-v>` first: `<C-v>A` types `A`. To turn a key off, set it to `false`,
such as `keymaps = { insert_draw_up_left = false }`.

In normal mode, `E`, `A` and `D` do what they always do. To draw with them there too,
choose keys yourself:

```lua
opts = {
  keymaps = {
    draw_up_left = "Q",
    draw_up_right = "E",
    draw_down_left = "A",
    draw_down_right = "D",
  },
}
```

Select with `<C-v>` or by dragging the mouse, then:

| Key | Action |
| --- | --- |
| `<localleader>s` | box around the selected text |
| `<localleader>S` | same, with the first row as title |
| `<localleader>i` | same, for a condition |
| `<localleader>m` | move the selection |
| `<localleader>x` | erase the selected lines, keep text |
| `<localleader>b` | box |
| `<localleader>l` | line |
| `<localleader>a` | arrow, pointing at the cursor |
| `<localleader>L` `<localleader>A` | line and arrow the other way: sloped, or with elbows if `connectors = "direct"` |
| `<localleader>e` | ellipse |

Mouse: ctrl-drag moves the selected block. Shift-drag paints with the brush, which
is register `a` unless you choose another one with `:SetBrush b`.

## Commands

| Command | Action |
| --- | --- |
| `:DrawIt [mode]`, `:DIstart [mode]` | start, or change the line style |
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
  connectors = "direct",      -- sloped lines from \l and \a, "elbow" is the default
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
- There is no default toggle key; set `toggle_key`.
- Erasing is toggled with `<BS>` instead of `<Space>`, which is the leader.
- `g:drawit_mode`, `g:drawit_insertmode` and `SetDrawIt()` are replaced by the
  options `mode`, `insert_mode` and `chars`.
- `'textwidth'` is no longer set to 72 when you stop.
- Boxes and straight lines join the lines they meet instead of overwriting them.
- Fill replaces only the character under the cursor, so text inside the area
  is kept, and it refuses to fill an area that is not closed.
- `\s` draws a box around text instead of padding with blanks, and `:Canvas` and
  the gVim menu are gone. Drawing works past the end of a line without padding.

## Tests

```sh
nvim --clean --headless -l tests/run.lua
```

## License

DrawIt's own permissive license, see [LICENSE](LICENSE).
