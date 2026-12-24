# Agent Pets

A [Rex](https://www.superlogical.com/rex/docs) block that shows one cat for every agent you have running. The cat runs while the agent works, waves when it needs you, holds up a ✓ when it is done, and sleeps when it is idle. Click a cat to go to that agent's pane.

```
Agent Pets  1 needs you · 1 done · 1 working · 1 idle

  /\_/\ ?       /\_/\ ✓       /\_/\         /\_/\
 ( O.O )/      ( ^.^ )       ( o.o )       ( -.- )
  (")(")        (")(")        /|  |\        (")(")
 work·3        work·4        work·2        work·5
 needs you 3s  done 3s       working 3s    idle

1/4 work·3 demo · needs you · Deploy to prod?
```

It is a native Rex block plugin written in Lua: there is no pty, shell or child process behind the pane. It is one file with no dependencies.

## Requirements

- Rex Server 1.1.0-preview.4. Lua block plugins are an experimental, undocumented Rex API, so other versions may not work.
- Agents that report their status with the [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status) (OSC 7501). A terminal that reports nothing gets no cat. Tested with Claude Code and Pi.

## Install

1. Put `plugin.lua` where Rex looks for Lua modules, under the name `agent_pets.lua`:

   ```sh
   git clone https://github.com/0xfelixli/agent-pets ~/agent-pets
   ln -s ~/agent-pets/plugin.lua ~/.config/rex/agent_pets.lua
   ```

2. Declare the plugin in `~/.config/rex/init.lua`:

   ```lua
   rex.plugin{ name = "agent_pets", module = "agent_pets" }
   ```

3. Load it:

   ```sh
   rex config reload
   ```

`rex block types` now lists `felix.pets.bar`.

## Use

Open the bar beside the focused pane:

```sh
rex block new felix.pets.bar
```

Or as a strip below the pane you are in:

```sh
rex block new -b "$REX_BLOCK" --split=below --ratio 30 felix.pets.bar
```

The bar lists every terminal that reports a status, across all sessions on the server. Cats are sorted by how much they need you, and each one is named after its session and the position of its tab.

| Cat | Status | Meaning |
| --- | --- | --- |
| Waving, with `!` or `?` | `blocked` | The agent is waiting for you. `?` means it asked a question. |
| Dizzy, with `x` | `error` | The agent failed and stopped. |
| Happy, with `✓` | `done` | The agent finished and you have not looked yet. |
| Running | `working` | The agent is working. |
| Asleep | `idle` | The agent is waiting for its next instruction. |

The pane title shows `● N` while N agents are blocked or failed. The last line shows the selected agent's program and its latest message.

| Key | Action |
| --- | --- |
| Click a cat | Go to its pane |
| `h` `j` `k` `l` or arrows | Move the selection |
| `Enter` | Go to the selected cat's pane |
| `r` | Rescan now |
| `q` | Close the bar |

The bar also has two methods for scripts:

```sh
rex block call -b BAR pets                       # the agents it shows, as JSON
rex block call -b BAR go '{"id":"block:<uuid>"}'  # go to a terminal's pane, as a click does
```

## Test

`test.sh` starts a separate Rex server with its own socket, configuration and state directory, opens fake agents in each status, and checks the screen, the order, the selection and the three ways to go to a pane. It does not touch the server you are using. It needs `jq`.

```sh
./test.sh   # prints the bar and PASS
```

Run it after you upgrade Rex.

## After changing the code

```sh
rex api call server.plugin_restart '{"name":"agent_pets"}'
```

A bar that was already open keeps its old list of methods, so close and reopen it after you add or remove one.

## Limitations

- The bar rescans every 2 seconds while at least one bar is open, so a status change can take that long to show.
- Going to a pane in another session switches the Rex app that owns the bar's size. With several apps connected, that may not be the one you clicked in.
- It shows the agents in one Rex server's sessions, not those on your other Rex servers.
- The cats are text. Rex does not offer graphical block UI yet.
- The comments in the code are in Chinese.
