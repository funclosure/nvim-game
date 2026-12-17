# Design: a Neovim game with Claude as co-editor

Status: the first version is built. This file is the design and the decisions behind it; `README.md` says how to run and play it. Where the build differs from the first draft, this file follows the build.

## The idea

You open the game and land in real Neovim. Claude writes a small piece of text into the buffer and shows a target. You edit until the buffer matches the target, in as few keystrokes as you can. The game counts every key. Claude hints when you ask, reviews the keys you pressed, and makes new challenges.

It is the [Swift array game](https://github.com/funclosure/swift-array-game) moved into the editor: the real tool gives the feedback, Claude coaches through `claude -p` with your login, and anything Claude claims is checked on the Mac before you see it.

## What you see

```text
 Claude                       │ 10/16  Inside the quotes                   textobject
                              │  1 let title = "▏"
Change the title to "Inbox".  │                 ▲ Claude: You can change everything …
                              │~
Claude  hint 1                │~
You can change everything     ├───────────────────────────────────────────────────────
between two quotes in one go, │ target  1 line to go        has to go   ▏missing here
without moving there first.   │  1 let title = "Inbox"
                              │
<Space> then a key:           │
h hint   w watch   a ask      │
r again   n next   m map      │
                              │
──────────────────────────────┤
› Ask Claude  <Space>a        │
 keys 3   par 9   ★★★ up to 9   ★★ up to 18                        0:00   last: c i "
```

- **Left:** Claude's pane: the goal, hints, the review, answers to your questions. Under it, the chat box where you type a question to Claude (`<Space>a`). It is on the left so it sits next to where your text starts.
- **Top right:** the buffer you edit. Text that has to go is highlighted in red, a thin green bar shows where text is missing, and a green note shows where whole lines are missing.
- **Bottom right:** the target. Text your buffer does not have yet is highlighted in green; lines already right are dimmed.
- **Bottom line:** keys so far, par, and the last keys you pressed.

It runs in a terminal, so it works over SSH and mosh with no port forwarding.

## How Claude joins the session

Three parts.

1. **The game is a Lua plugin inside Neovim.** It is the referee: it counts keys, compares the buffer with the target, and keeps score. This needs no Claude, so feedback is instant and the built-in challenges work offline.
2. **Claude is called with `claude -p`** at four moments: a new challenge, a hint, the review after you solve, and a question from you. It uses the login the `claude` CLI already has, with no tools and no MCP servers, as in the Swift game. Each call gets the current state as text (challenge, buffer, cursor, your keys) and answers in JSON. The plugin then acts for Claude in the session: it types the challenge into the buffer with a cursor labelled "Claude", pins a hint next to the text it is about, and plays back a solution.
3. **Neovim listens on a private socket** (`nvim --listen`). A second program can connect and call the game's verbs: read the state (`state()`), offer a challenge (`offer()`), say something and point at a place (`say()`). The first version uses this for tests that play the real game from outside. It is also the door for a live Claude Code session beside the editor, which is not in the first version.

Claude can also edit your buffer when you ask it to in the chat (added on 2026-12-15, after the question "can Claude co-edit?"). It replies with an action: put the start text back, undo, or type keys. Typed keys are run on a copy of your buffer in the sandboxed Neovim, and the game writes the resulting text into your buffer frame by frame, with Claude's cursor shown. A challenge Claude helps to finish is not scored.

Claude does not get the socket itself. The socket gives full control of the editor, shell commands included, and every move would cost a model turn. So Claude gets words in and gives JSON out, and the game checks the JSON before anything reaches the buffer.

## What a challenge is

```json
{
  "id": "inside-quotes",
  "title": "Inside the quotes",
  "kind": "textobject",
  "goal": "Change the title to \"Inbox\".",
  "filetype": "swift",
  "start": ["let title = \"untitled draft\""],
  "cursor": [1, 0],
  "target": ["let title = \"Inbox\""],
  "keys": "ci\"Inbox<Esc>",
  "hint": "You can change everything between two quotes without moving there first.",
  "teaches": ["i\""]
}
```

- `start` and `cursor` are where you begin. `target` is what the buffer must become.
- `keys` is the reference solution in Vim notation. It stays hidden until you solve the challenge or press watch.
- `kind` is the type of challenge: `motion`, `insert`, `operator`, `textobject`, `repeat`, `search`, `visual`, `register`, `macro`, `ex`.
- `teaches` lists the commands it practises, one id per command: `c` and `i"`, not `ci"`. The game has a one-line explanation for each of about ninety commands. When a command is new to you, Claude's pane shows that line before you start: "`x` deletes the character under the cursor". The game starts from zero, so the first challenges lean on this.
- A challenge is small: up to 8 lines of up to 60 characters, plain ASCII.

## How it is checked and scored

- **Keys:** every key you type counts once. That is the key you press, not what a mapping expands to. `<Esc>`, `<CR>` and each character typed in Insert mode count as one each. Undo counts. Game keys (`<Space>` and a letter) and the keys of a `:Game` or `:Challenge` command line do not count.
- **Solved:** the buffer equals the target exactly, you are back in Normal mode, and no macro is being recorded. The game checks after every change.
- **Par:** the number of keys in the reference solution. The reference is replayed in a real Neovim first, so par is always reachable. It uses only commands you have met by that challenge, so par is fair for where you are.
- **Stars:** ★★★ at par or under, ★★ within twice par, ★ for solving it at all.
- **Beat par** and your keys become the new par for that challenge. Coming back to an early challenge with a command you learned later is one way to do it.
- Time is shown but not scored. `<Space>r` starts the challenge again.
- Progress, your best keys and your history are saved in `data/progress.json` (not in git).

## The coach

- **Hint** (`<Space>h`): the first hint of a built-in challenge is already written, so it appears at once. Later hints come from Claude, which sees your buffer, cursor and keys so far. A hint is one nudge, and may point at a place in the buffer. The third hint names the command.
- **Review** (after a solve above par, in the background): Claude sees your full key log next to par and gives one or two short tips, such as "`llllll` could be `f,`". If it says a shorter way exists, it must give the keys. The game replays them and shows the claim only if it is true: "Checked: `ci"Inbox<Esc>` does it in 9 keys." A solve at par or under needs no review and makes no Claude call.
- **Watch** (`<Space>w`): plays a checked solution in your buffer, key by key, then resets so you try it yourself.
- **Ask** (`<Space>a`, or `:Game ask …`): a question in your own words, typed in the chat box under Claude's pane. It can be about the challenge, about Vim in general, or about the game. The answer appears in Claude's pane, and Claude remembers the conversation for that challenge. Keys in an answer are replayed too, and marked as checked or not. What you type in the chat box is not counted. Asked to act ("revert my changes", "undo that", "do the next step"), Claude does it in your buffer: one `u` undoes its whole edit, its keys are not counted as yours, and it leaves the buffer alone if you changed it while it was answering.
- **Stuck:** at three times par, or after a minute with no change, Claude's pane offers a hint. This costs no model call.

## New challenges from Claude

`<Space>n` goes to the next challenge, and after the last one asks Claude for a new one. `<Space>c` asks for a new one at any time. `:Challenge [easier|harder] [theme]` asks with a step and a theme, for example `:Challenge harder macros on Swift code`.

1. Claude gets the existing challenges, your stars per kind, the commands you have met, the keys you lean on (from your key logs), the step you asked for (easier, same, harder) and the theme.
2. Claude replies with a challenge in the JSON shape above, including the target it intends and its reference keys. The reference may use the commands you have met and at most one new one. The game checks this against `teaches`; a theme you name lifts the limit.
3. The game replays the keys on the start text in a sandboxed Neovim with the same settings and filetype as your buffer. The replay must end in Normal mode with no error, the result must equal the target Claude gave, and the target must differ from the start.
4. If a check fails, Claude gets one retry and is told what its keys really produced. If it fails again, you see "Claude couldn't make one this time".
5. The challenge is saved in `data/generated.json` (not in git). Claude favours kinds you have done least or scored lowest in.

Step 3 matters. In a test with three sample challenges from Sonnet, two were right, and the third's macro turned `let b = 2` into `let b = const;`. The replay caught it. In the built game, nine new challenges were asked for at three points of progress: all nine passed the checks, eight on the first reply and one on the retry, in about 10 s each.

## The first challenges

The game starts from zero: moving, deleting, inserting. All sixteen below were replayed in a sandboxed Neovim 0.12.6 with their filetype loaded. The targets and key counts come from that run.

**The first eight, from zero.** Each brings in one or two new keys.

| # | Title | New keys | Start → target | Reference keys | Par |
|---|---|---|---|---|---|
| 1 | One letter too many | `l` `h` `x` | `Helllo, Neovim.` → `Hello, Neovim.` | `llx` | 3 |
| 2 | Up and down | `j` `k` | `apples` / `ppears` / `plums` / `grrapes` → spelled right | `jxjjlx` | 6 |
| 3 | Insert | `i` `<Esc>` | `I use vim every day.` → `I use Neovim every day.` (cursor starts on `vim`) | `iNeo<Esc>` | 5 |
| 4 | Word by word | `w` `b` `dw` | `Move word by by word, not letter by letter.` → one `by` | `wwdw` | 4 |
| 5 | Both ends | `I` `A` | `buy milk and eggs` → `- buy milk and eggs.` | `I- <Esc>A.<Esc>` | 7 |
| 6 | Whole lines | `dd` | `milk` / `milk` / `eggs` / `rice` / `rice` → no repeats | `ddjjdd` | 6 |
| 7 | A new line | `o` | `1. Wake up` / `3. Write code` → with `2. Coffee` between | `o2. Coffee<Esc>` | 11 |
| 8 | Change a word | `cw` | `The sky is green today.` → `blue` | `wwwcwblue<Esc>` | 10 |

`u` (undo) and `<Space>r` (start again) are shown from the first challenge.

**The next eight** build the Vim grammar on top of that.

| # | Title | Kind | Start → target | Reference keys | Par |
|---|---|---|---|---|---|
| 9 | Cut a word | operator | `Ship the new old design today` → without `old` | `3wdw` | 4 |
| 10 | Inside the quotes | textobject | `let title = "untitled draft"` → `"Inbox"` | `ci"Inbox<Esc>` | 9 |
| 11 | Up to | motion | `send(message, to: bob, urgent: true)` → without `to: bob, ` | `ftdtu` | 5 |
| 12 | Same again | repeat | three `import` lines → each ends with `;` | `A;<Esc>j.j.` | 7 |
| 13 | Move a paragraph | register | recipe sections Bake, Mix, Serve → Mix, Bake, Serve | `dap}p` | 5 |
| 14 | Column of dashes | visual | `milk` / `eggs` / `rice` → `- milk` / `- eggs` / `- rice` | `<C-v>2jI- <Esc>` | 7 |
| 15 | Rename everywhere | ex | `tmp` on three lines of Swift → `total` | `:%s/tmp/total/<CR>` | 15 |
| 16 | Record once | macro | four `let x = n` lines → `const x = n;` | `qqcwconst<Esc>A;<Esc>+q3@q` | 18 |

After these, new challenges come from Claude.

## Safety

- `claude -p` runs with no tools, no MCP servers and no saved session, in an empty temp directory. Buffer text in a prompt is marked as data, not instructions.
- Text from Claude enters your editor only as text: buffer lines, the pane and labels. Control characters in it are replaced by spaces. **Keys written by Claude never run in your Neovim.** They run in a separate headless `nvim --clean` under `sandbox-exec`: no network, no child processes, no writes outside its temp directory, no reads of your home folder, and a 2 s limit. Watch shows frames recorded there, and so does an edit Claude makes in your buffer: the game writes the frames in as text. Apart from that, Claude can only ask the game to put the start text back or to undo.
- Neovim 0.12 has no restricted mode (`-Z` is gone). In a test, a plain replay of `:!touch …` did create the file. Under the sandbox the same keys failed, and so did `:w` to a file outside the temp directory. So the sandbox is the guard. `sandbox-exec` is deprecated but works on macOS 27. Without it, the game replays only the built-in references and refuses keys from Claude.
- The socket is a Unix socket in a directory only you can open. It is never a network port.

## What was built

```text
bin/nvim-game             starts a clean Neovim with only the game, on a private socket
game.lua                  the one config file that Neovim loads
lua/nvim-game/init.lua    setup, game keys, commands
lua/nvim-game/engine.lua  the referee: key counter, checker, stars, par, when Claude is asked
lua/nvim-game/ui.lua      the windows, the chat box, the marks, hint labels, Claude's cursor, the map
lua/nvim-game/diff.lua    finds the text that has to go and the places where text is missing
lua/nvim-game/claude.lua  the claude -p calls, their prompts and the checks on every reply
lua/nvim-game/replay.lua  replays keys in a sandboxed Neovim and records frames
lua/nvim-game/child.lua   what runs inside that sandboxed Neovim
lua/nvim-game/env.lua     editor settings shared by the game and the replay
lua/nvim-game/levels.lua  the built-in challenges
lua/nvim-game/keys.lua    key notation, and the one-line explanation of each command
lua/nvim-game/store.lua   progress and Claude's challenges, as JSON in data/
test/                     replays every built-in; plays the game over the socket
```

Lua only, no dependencies. It needs Neovim 0.12 and, for the coach and new challenges, the `claude` CLI. Settings are listed in `README.md`; the main one is `GAME_COACH_MODEL` (default `sonnet`).

## Checked on this Mac

- A second client joined a running Neovim over its socket, wrote buffer lines, pinned a label and typed keys. The key counter inside Neovim saw each key: `ci"hello world<Esc>` counted as 15.
- A separate headless Neovim replayed a key sequence and returned the buffer, the mode and the key count, also under `sandbox-exec`.
- `claude -p` with no tools returned challenge JSON in the shape above.
- After the build: `test/run` passes. `test/levels.lua` replays all sixteen built-ins and shows that a shell command, a file write, a read in the home folder and a network connection get out without the sandbox and not with it. `test/diff.lua` checks what gets marked in the buffer. `test/play.lua` plays the real game over its socket with a stand-in for `claude`. The real `claude` CLI gave hints, a review, an answer and new challenges in the running game.

## Decisions

1. **How Claude takes part.** Decided on 2026-12-15: inside the game, as described here. Claude speaks at set moments and each answer is checked. The other option was a live Claude Code session in the pane beside Neovim that edits the buffer through the socket; it stays possible later.
2. **Which Neovim.** Decided on 2026-12-15: clean stock Neovim (`nvim --clean`, plus the game). Par is exact and what you learn works anywhere. The other option was your own LazyVim setup, where plugins change what some keys do, so par can be off.
3. **Where the challenges start.** Decided on 2026-12-15: from zero (moving by word and line, deleting, inserting). The first eight challenges above cover that; the eight drafted earlier follow as 9 to 16. The other options were to start at those eight, or further on (registers, macros, `:g`).

## Not in the first version

- A live Claude Code session beside Neovim.
- Challenges about moving only, with no text change.
- More than one file or window.
- Timed runs and sharing scores.
