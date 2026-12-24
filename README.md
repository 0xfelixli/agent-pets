# Agent Pets

A [Rex](https://www.superlogical.com/rex/docs) block that shows one cat for every agent you have running, with the ones that need you first. It is an inbox for your agents: see who is waiting, read what they said, answer them, and hand work from one to another, without leaving the pane.

```
Agent Pets  1 needs you · 1 to review · 1 working · 1 resting
  /\_/\ ?           /\_/\ ✓           /\_/\             /\_/\
 ( O.O )/          ( ^.^ )           ( o.o )           ( -.- )
  (")(")            (")(")            /|  |\            (")(")
 Deploy the API    Fix login flow    Write the tests   Update the docs
 work·3 4m         work·4 12m        work·2 38s        work·5

1/4 Deploy the API · work·3 · claude-code · needs you · Deploy to prod?
space next · enter go · v peek · i reply · s seen · ? keys · q close
```

It is a native Rex block plugin written in Lua: there is no pty, shell or child process behind the pane.

## What it does

- **A queue of what needs you.** Agents that are waiting for an answer come first, then failed ones, then finished ones you have not looked at, each group ordered by how long it has waited. `space` moves through them.
- **Preview and answer in place.** `v` opens a second pane with the selected agent's screen. `i` sends an agent its next instruction. `tab` in the preview pane turns on remote control, which is how you answer a dialog: every key you press goes to that agent while you watch its screen.
- **Tasks.** Each cat is named after what its agent works on: a name you give it, or the terminal's title. `a` starts a new agent on a task.
- **Conflict radar.** Two agents working in the same git work tree (or the same directory) get a `⚠`, because they can overwrite each other's changes.
- **Hand-offs.** Send one message to several agents, hand one agent's output to another, or set up "when this one finishes, tell that one".

## Requirements

- Rex Server 1.1.0-preview.4. Lua block plugins are an experimental, undocumented Rex API, so other versions may not work.
- Agents that report their status with the [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status) (OSC 7501). A terminal that reports nothing gets no cat. Tested with Claude Code and Pi.

## Install

1. Link the repository into Rex's configuration directory under the name `agent_pets`:

   ```sh
   git clone https://github.com/0xfelixli/agent-pets ~/agent-pets
   ln -s ~/agent-pets ~/.config/rex/agent_pets
   ```

2. Declare the plugin in `~/.config/rex/init.lua`:

   ```lua
   rex.plugin{ name = "agent_pets", module = "agent_pets" }
   ```

3. Load it:

   ```sh
   rex config reload
   ```

`rex block types` now lists `felix.pets.bar` and `felix.pets.peek`.

## Use

Open the bar as a strip below the pane you are in:

```sh
rex block new -b "$REX_BLOCK" --split=below --ratio 30 felix.pets.bar
```

The bar lists every terminal that reports a status, across all sessions on the server. It updates as soon as an agent's status changes.

| Cat | Status | Meaning |
| --- | --- | --- |
| Waving, with `!` or `?` | `blocked` | The agent is waiting for you. `?` means it asked a question. |
| Dizzy, with `x` | `error` | The agent failed and stopped. |
| Happy, with `✓` | `done` | The agent finished and you have not reviewed the result. |
| Running | `working` | The agent is working. |
| Asleep | `idle`, or reviewed | The agent is waiting for its next instruction, or you have reviewed its result. |

Under each cat are its name and where it lives: the session, the position of its tab, and how long it has been in this state. The pane title shows `● N` while N agents are blocked or failed.

### Reviewing

Going to an agent's pane (`enter` or a click) marks its result reviewed, and so does replying to it. `s` marks it without going there, or takes the mark back. A reviewed cat goes to sleep until the agent produces a new result. The marks are kept in `~/.local/state/agent-pets/state.json`.

Rex has no way to clear an agent's `done` status from outside, so "reviewed" is the bar's own record and other Rex views do not know about it.

### Preview and remote control

`v` opens the preview pane next to the bar. It follows the bar's selection and refreshes every second. Scrolling up loads the agent's recent history. For Claude Code, the input box at the bottom of its screen is left out so that a short pane shows the answer.

`tab` in the preview pane turns on remote control. Until you press `ctrl+]` or the pane loses focus, every key goes to the agent, exactly as if you typed it in its terminal, and its whole screen is shown. Remote control stays on the agent you turned it on for: the preview stops following the bar's selection, and it turns off if that agent's terminal closes.

This is how you answer an agent that is `blocked`. It is showing a dialog, where typed text goes nowhere and `enter` picks whichever option is highlighted, which is not always "yes". So `i` and the hand-off keys refuse to send to a blocked agent, and there is no one-key "approve": you look at the dialog and press its own keys.

### Tasks

A cat is named, in this order, after: the task name you gave it (`t`), the task found in the optional task files below, the terminal's title, the program's name.

`a` asks for a task and starts a new agent on it in a new tab of the bar's session, in the selected agent's directory. The command is `claude <task>` unless you set `spawn`.

### Conflict radar

An agent's place is the git work tree it runs in, or its directory outside a repository. When two or more agents are `working` or `blocked` in the same place, each gets a `⚠`, the first line counts them, and the last line says who shares the place. `w` moves between them. Two work trees of the same repository are different places. The home directory is not counted.

### Hand-offs

`m` marks cats (`●`). Then, with a cat selected:

- `b` sends one message to every marked agent, or to the selected one when none is marked.
- `p` hands the selected agent's work to the marked agents: each gets your instruction followed by the selected agent's latest output (up to 80 lines).
- `c` sets up a chain: when the selected agent finishes, the marked agents get your message followed by its output. A chain fires once, is shown as `→`, and survives a restart of Rex. `C` cancels it.

An agent that is `blocked` is skipped by `b` and `p`, and the bar says so. A chain waits for it instead: the message is delivered when the agent stops being blocked, for up to an hour.

A chain is cancelled, and the bar says so, if a different program finishes in the source's terminal than the one that ran there when you set the chain. If a terminal reports several statuses (an agent with helpers), it counts as finished only when none of them is still working.

## Keys

In the bar:

| Key | Action |
| --- | --- |
| `space` | Select the next agent that needs you |
| `enter`, or a click | Go to the agent's pane |
| `h` `j` `k` `l`, arrows | Move the selection |
| `v` | Open or close the preview |
| `i` | Send the selected agent a line of text (not while it is blocked) |
| `s` | Mark reviewed, or not reviewed |
| `t` | Name the selected agent's task |
| `a` | Start a new agent |
| `o` | Open the task's link |
| `w` | Next agent in the same directory |
| `m` / `M` | Mark the selected agent / clear all marks |
| `b` | Send a message to the marked agents |
| `p` | Hand off to the marked agents |
| `c` / `C` | Chain to the marked agents / cancel chains |
| `r` | Rescan now |
| `?` | Show the keys |
| `q` | Close |

In the preview: `tab` remote control (`ctrl+]` leaves), `i` reply, `space` next, `enter` go, `s` reviewed, `j` `k` and paging keys scroll, `q` close.

Every bar key except the movement keys is a block method with a title, so you can rebind it with `rex.bind` and call it from scripts:

```sh
rex block call -b BAR pets                              # the agents, as JSON
rex block call -b BAR go '{"id":"block:<uuid>"}'         # go to a terminal's pane
rex block call -b BAR reply '{"text":"yes, go ahead"}'   # reply to the selected agent
rex block call -b BAR conflicts                          # who shares a directory
rex block call -b BAR chains                             # chains that are waiting
```

## Settings

All optional, in the `settings` table of `rex.plugin`:

```lua
rex.plugin{ name = "agent_pets", module = "agent_pets", settings = {
  spawn = { "claude" },               -- command for a new agent; the task is added as the last argument
  state = "/path/to/state.json",      -- where reviewed marks, task names and chains are kept
} }
```

### Task files

If you start agents with a dispatcher of your own, the bar can name their cats after the tasks it gave them. It only reads these files.

- `workers`: a JSON file `{ "_meta": { "rex_session": "session:…" }, "<key>": { "name": "…", "block": "block:…" } }`. An agent matches an entry by its terminal block, or by a tab label equal to the first 40 characters of `name` in the session `_meta.rex_session`.
- `board`: a JSON file `{ "sections": { "todo": [ … ], "listing": [ … ], "skipped": [ … ] } }` whose items have `id`, `action`, `link`, `urgent` and `slack: { channel, thread_ts }`. The item whose `channel:thread_ts` equals the worker's key gives the cat its name and link.
- `agents`: a path. When set, the bar writes `{ "<board item id>": { "state", "block", "session_id", "at" } }` there, so the board can show which items an agent has finished.

## What it sends, and when

- Nothing is sent to an agent while you look: opening, scanning, selecting, previewing and scrolling only read.
- Input is sent only when you reply, broadcast, hand off, press keys in remote control, or when a chain you set up fires.
- Before it sends a message, the bar checks that the program that reported the agent's status is still the one running in that terminal. If the agent has exited and left a shell behind, nothing is sent, because the shell would run the text as commands. Remote control has no such check: it types into whatever you see.
- A hand-off or a chain pastes one agent's output into another agent's prompt. The output is placed between two marker lines and labelled as material, not instructions, but the receiving agent still reads it. If the first agent can be made to print hostile text (for example by a web page it read), a chain passes that text on with nobody watching. Use chains between agents whose input you trust.
- Titles, status messages and screen text come from the programs in your terminals. The bar shows them as text.

## Test

`./test.sh` runs the checks in `tests/`. Each one starts a separate Rex server with its own socket, configuration and state directory, opens fake agents, and drives the panes. It does not touch the server you are using. It needs `jq`.

```sh
./test.sh          # all
./test.sh relay    # one
```

Run it after you upgrade Rex.

## After changing the code

```sh
rex api call server.plugin_restart '{"name":"agent_pets"}'
```

A pane that was already open keeps its old list of methods, so close and reopen it after you add or remove one. `init.lua` describes the files and how to add a feature module.

## Limitations

- Going to a pane in another session switches the Rex app that owns the bar's size. With several apps connected, that may not be the one you clicked in.
- It shows the agents in one Rex server's sessions, not those on your other Rex servers.
- An agent's directory and title are read every 10 seconds, so the conflict radar can lag by that much after an agent changes directory.
- The cats are text. Rex does not offer graphical block UI yet.
- The comments in the code are in Chinese.
