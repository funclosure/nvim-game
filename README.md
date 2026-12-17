# Neovim game

A game for learning Neovim, played inside real Neovim, with Claude as co-editor. It starts from zero: you don't need to know a single key.

Claude writes a small piece of text into the buffer and shows a target. You edit until the buffer matches the target, in as few keys as you can. The game counts every key you type. Claude hints when you ask, reads the keys you pressed, and makes new challenges.

```text
 Claude                       │ 2/16  Up and down                              motion
                              │  1 apples
Two fruits are misspelled.    │  2 ppears
Fix ppears and grrapes.       │  3 plums
                              │  4 grrapes
New keys                      │~
j  moves one line down        │~
k  moves one line up          │~
                              ├───────────────────────────────────────────────────────
<Space> then a key:           │ target  2 lines to go       has to go   ▏missing here
h hint   w watch   a ask      │  1 apples
r again   n next   m map      │  2 pears
                              │  3 plums
──────────────────────────────┤  4 grapes
› Ask Claude  <Space>a        │
 keys 0   par 6   ★★★ up to 6   ★★ up to 12                                    last:
```

It is listed in the [Wohn playground](https://github.com/funclosure/wohn-playground), a list of things to try from inside [Wohn](https://github.com/funclosure/wohn), and it runs on its own too.

## What it needs

| Need | Check | If it's missing |
|---|---|---|
| **Neovim 0.12** or later | `nvim --version` | `brew install neovim` |
| **macOS** | | The game uses macOS's `sandbox-exec` to replay keys that Claude wrote. |
| Optional: **Claude Code**, signed in | `claude --version` | [claude.com/claude-code](https://claude.com/claude-code) |

- There is nothing to install or build: the game is Lua that Neovim loads, with no plugins and no dependencies. It was written and tested on Neovim 0.12.6.
- Without Claude Code you still have the sixteen built-in challenges, their first hints and Watch. With it you also get further hints, a review of your keys, answers to your questions, edits in your buffer and new challenges. No API key is used: the game calls `claude -p` with the login you already have.
- On a system without `sandbox-exec` the built-in challenges still work, but the game refuses to run keys from Claude, so there are no new challenges and no checked suggestions.

## Run it

```sh
git clone https://github.com/funclosure/nvim-game
cd nvim-game
bin/nvim-game
```

This starts a clean Neovim that loads only the game. Your own Neovim config and plugins are not used, so every key does what stock Neovim does. It runs in a terminal, so it also works over SSH and mosh.

In Wohn, take it from the Playground row on the shelf and press Try: it plays in its session's Play tab.

To leave, type `:q` and press Enter. `:wq`, `:x`, `ZZ` and `<Space>q` leave too. There is no file to write, so `:w` only says so. Your progress saves itself.

## Your first minute

1. The first challenge shows `Helllo, Neovim.` at the top right, and the target `Hello, Neovim.` under it. The extra `l` is marked in red.
2. Claude's panel on the left explains the keys you need: `l` moves one character right, `x` deletes the character under the cursor.
3. Press `l` twice, then `x`. The buffer matches the target: solved in 3 keys, which is par, so ★★★.
4. Press `<Space>` then `n` for the next challenge. `<Space>` then `h` gives a hint, and `<Space>` then `w` shows you how it's done.
5. If something goes wrong, `u` undoes your last change, and `<Space>` then `r` starts the challenge again.

## How to play

Claude's panel is on the left, next to where your text starts. Edit the buffer at the top right until it equals the target below it. The game marks what is left to do:

- **In your buffer**, text that has to go is highlighted in red. A thin green bar shows where text is missing. A green note between two lines shows where whole lines are missing.
- **In the target**, text your buffer does not have yet is highlighted in green. Lines that are already right are dimmed.

The marks follow you as you type. They are drawn on top of the text and are not part of it: the cursor skips the bar, and nothing is counted.

Game keys are `<Space>` and a letter, in Normal mode. They never count as keys.

| Key | Does |
|---|---|
| `<Space>h` | A hint. The first comes with the challenge; later ones come from Claude and look at your buffer and your keys. |
| `<Space>w` | Watch: Claude plays a checked solution in your buffer, then it is your turn again. Any key stops it. |
| `<Space>a` | Ask Claude: puts the cursor in the chat box under Claude's panel. |
| `<Space>r` | Start the challenge again. |
| `<Space>n` | Next challenge. After the last one, Claude makes a new one. |
| `<Space>p` | Previous challenge. |
| `<Space>m` | The map: every challenge with your stars. `Enter` opens one. |
| `<Space>c` | A new challenge from Claude, now. |
| `<Space>q` | Quit. |

### Chatting with Claude

The chat box sits under Claude's panel. Press `<Space>a`, type a question, and press Enter. `<Esc>` goes back to your buffer without sending. Ask anything: about this challenge, about Vim ("how do I undo?"), or about the game. The answer appears in Claude's panel, and Claude remembers the conversation for that challenge. What you type in the chat box is not counted, and your cursor stays where it was.

Claude is also a co-editor: ask it to do something in your buffer and it does.

| You ask | Claude does |
|---|---|
| "revert my changes", "start over" | Puts the start text back and resets the key count. |
| "undo that" | Undoes your last change. |
| "fix the first one for me", "do the next step", "just do it all" | Types the keys in your buffer while you watch, and tells you which keys they were. One `u` undoes the whole edit. |

Keys Claude types are not counted as yours. A challenge Claude helps to finish is solved but not scored: `<Space>r` starts it again for you to do on your own. If you change the buffer while Claude is still answering, Claude leaves it alone.

The same exist as commands: `:Game hint`, `:Game ask why not dw?`, and so on. `:Challenge [easier|harder] [theme]` asks Claude for a new challenge, for example `:Challenge harder macros on Swift code`. The keys of these command lines are not counted either.

## Scoring

- **Every key you type counts once**: the key you press, `<Esc>`, `<CR>`, each character typed in Insert mode, and undo.
- **Solved** means the buffer equals the target exactly and you are back in Normal mode.
- **Par** is the key count of a reference solution that was replayed in a real Neovim. The built-in references use only commands you have met by that challenge.
- **Stars:** ★★★ at par or under, ★★ within twice par, ★ for solving it.
- **Beat par** and your keys become the new par for that challenge.
- A challenge Claude helps to finish (see "Chatting with Claude") is not scored.
- Time is shown but not scored.

## What's in it

- **Sixteen built-in challenges.** The first eight start from zero: moving, deleting, inserting. The next eight build the Vim grammar: counts, text objects, `f` and `t`, the dot command, paragraphs, block selection, `:s`, macros.
- **New keys, explained.** When a challenge brings a command you have not met, Claude's panel explains it in one line before you start.
- **Hints** pinned in the buffer, under the text they are about.
- **Review.** When you solve above par, Claude reads your key log and gives one or two tips. If it names a shorter line, the game replays that line first and shows it only if it works: "Checked: `jxjjlx` does it in 6 keys."
- **Watch.** A checked solution played in your buffer, key by key.
- **New challenges from Claude.** Claude writes the text, the target and its reference keys. The game replays the keys in a sandboxed Neovim and accepts the challenge only if they produce the target. Claude favours kinds you have done least, and brings in one new command at a time unless you name a theme.
- **Progress** is kept in `data/` in this folder (not in git): stars, your best keys and history in `progress.json`, Claude's challenges in `generated.json`.

## Safety

- `claude -p` runs with no tools, no MCP servers and no saved session, in an empty temp folder. It reads a prompt and writes JSON back. The prompt says that buffer text and your words are data, not instructions.
- Text from Claude enters your Neovim only as text: buffer lines, the panel and labels. Control characters are replaced by spaces.
- **Keys written by Claude never run in your Neovim.** They run in a separate headless `nvim --clean` under `sandbox-exec`: no network, no child processes, no writes outside its own temp folder, no reads of your home folder, and a 2 s limit. Watch shows text frames recorded there.
- The same holds when Claude edits your buffer. Its keys run on a copy of your buffer in that sandbox, and the game writes the text that comes back into your buffer, step by step. Beyond that, Claude can only ask the game for two fixed things: put the start text back, or undo.
- Neovim 0.12 has no restricted mode, so the sandbox is the guard. `sandbox-exec` is deprecated but works on macOS 27; treat it as defence in depth. `test/levels.lua` checks that a shell command, a file write, a file read and a network connection get out without the sandbox and do not get out with it.
- The game's Neovim listens on a Unix socket in a folder only you can open. Whoever can open it controls the editor, so it is never a network port.

## Settings

Set these in the environment before you start the game.

| Variable | Default | Does |
|---|---|---|
| `GAME_COACH_MODEL` | `sonnet` | The model for `claude -p`. |
| `GAME_COACH` | on | `off` plays without Claude. |
| `GAME_CLAUDE_CMD` | `claude` | The CLI to call. |
| `NVIM_GAME_DATA` | `data/` in this folder | Where progress is kept. |
| `NVIM_GAME_NVIM` | `nvim` | The Neovim to start. |
| `GAME_SPEED` | `1` | Multiplies the animation delays; `0` switches them off. |

## A second client on the socket

The game's Neovim listens on a private socket (`:echo v:servername` shows the path, and `$NVIM_GAME_SOCKET` holds it inside the game). A second program can read the game and take part:

```sh
nvim --server "$SOCK" --remote-expr 'luaeval("require([[nvim-game]]).state_json()")'
```

- `require('nvim-game').state()` gives the challenge, your keys, the buffer and the panel.
- `require('nvim-game').say(text, { line, column })` says something in Claude's panel and can point at a place.
- `require('nvim-game').offer(challenge)` offers a challenge. It goes through the same checks as one from Claude.

The tests play the real game this way. A live Claude Code session beside the editor could join the same way; that is not built.

## How it fits together

```text
bin/nvim-game             starts a clean Neovim with only the game, on a private socket
game.lua                  the one config file that Neovim loads
lua/nvim-game/init.lua    setup, game keys, commands
lua/nvim-game/engine.lua  the referee: key counter, checker, stars, par, when Claude is asked
lua/nvim-game/ui.lua      the windows, the chat box, the marks, hint labels, Claude's cursor, the map
lua/nvim-game/diff.lua    finds the text that has to go and the places where text is missing
lua/nvim-game/claude.lua  the claude -p calls, their prompts and the checks on every reply
lua/nvim-game/replay.lua  replays keys in a sandboxed Neovim
lua/nvim-game/child.lua   what runs inside that sandboxed Neovim
lua/nvim-game/env.lua     editor settings shared by the game and the replay
lua/nvim-game/levels.lua  the built-in challenges
lua/nvim-game/keys.lua    key notation, and the one-line explanation of each command
lua/nvim-game/store.lua   progress and Claude's challenges, as JSON in data/
test/                     the three test suites, a stand-in for the claude CLI, and the privacy check
docs/design.md            the design and the decisions behind it
CLAUDE.md                 for an agent session beside you: how to coach you through the game
```

## Tests

```sh
test/run
```

- `test/levels.lua` replays every built-in challenge in the sandboxed Neovim, checks what the replay must refuse, and probes the sandbox.
- `test/diff.lua` checks what gets marked, on every built-in challenge and on half-finished edits.
- `test/play.lua` starts the real game headless and plays it over its socket: typed keys, hints, the review, watch, questions, new challenges, the map, a restart. Claude is `test/fake-claude`, so the tests make no Claude calls.
- The last sections of `test/play.lua` run `bin/nvim-game` in a real terminal (a pty), because some things only show with a screen: every way of quitting must end the game at once with no "Press ENTER" prompt, a note on the command line must fit a narrow terminal, and a closed terminal or a signal must leave no Neovim running.
- `test/privacy.test.ts` checks that no tracked file holds a home folder path, an email address or a tailnet host. It needs [Bun](https://bun.sh); `test/run` runs it when `bun` is installed and skips it otherwise.

## Not done yet

- A live Claude Code session beside the editor that joins over the socket.
- Challenges about moving only, with no text change.
- Removing a challenge Claude made (for now, edit `data/generated.json`).
- A sandbox on Linux.

## Licence

MIT. See [`LICENSE`](LICENSE).
