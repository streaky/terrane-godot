# Light Relay: a two-player duel

Light Relay starts at a main menu. It needs two Godot clients and one dedicated Terrane server; the server runs without Godot or a display. It is a two-seat game for trusted peers, not an Internet matchmaking or identity service.

![The Light Relay menu with an editable server address, Join and Quit.](../examples/target-room/screenshots/menu.png)

From the package root, run the server in its own terminal:

```sh
server=$(terrane build examples/target-room/server)
"$server" 127.0.0.1:47070
```

Build the client once and launch two instances of the staged game:

```sh
project=$(examples/target-room/build.sh)
godot --path "$project" &
godot --path "$project"
```

Choose **Join** on each main menu. For a LAN game, bind the server to its LAN address and enter that numeric address and port on both clients. Use the engage control to capture the mouse, **WASD** to move, the mouse to look, and primary click to launch a pulse. A pulse travels independently of the shooter. **Escape** releases the pointer; **Leave** returns to the menu without stopping the server. **Quit** closes only that client.

![A second player in the arena, visible from beside the central pillar.](../examples/target-room/screenshots/opponent.png)

## Who decides a kill?

The [client](../examples/target-room/src/) sends controls, not positions or score changes. Each client can report the contact it saw, as the shooter or as the opponent. The [server](../examples/target-room/server/) advances the [duel model](../examples/target-room/model/) on its own clock. Its accepted player movement, cover and traveling bolts decide the result; two reports cannot score twice, and withholding a report cannot prevent a kill. Clients show the server's score. There is no persistent player account or career score.

The [one-to-one networking package](../examples/target-room/net/) has no concept of a player, shot or Godot scene. A duel uses one connection per client. Delaying delivery in one direction is different from delaying the server's simulation: only the former changes which inputs arrive in time. Tests can advance the link clock without sleeping, while the dedicated process runs in real time.

To try a slow link, launch `"$server" 127.0.0.1:47070 --impaired`. This delays server-to-client frames with seeded jitter and a byte-rate cap per peer. It does not delay the simulation clock or simulate packet loss. Because the transport is ordered TCP, delayed frames cannot overtake each other. The graphical playtest uses this mode.

## Run the checks

```sh
terrane test examples/target-room/net
terrane test examples/target-room/model
examples/target-room/playtest/test.sh "$project"
# On a graphical display, also play a scored duel and capture both screens:
examples/target-room/playtest/test.sh "$project" --capture /tmp/duel-frames
```

The playtest starts its own server on an ephemeral loopback port. The headless run exercises two separate clients joining, leaving, and joining again. The display run supplies input to the shooter and checks the result on both clients; the second client does not need a display.
