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

The server applies each accepted movement command once, in sequence order, and acknowledges it after applying it. An idle tick does not repeat the last command. The server earns one movement step per tick and can spend up to two after a delay; this lets two ordinary inputs arrive together without letting a client set its own walking speed. After a snapshot, the client replays only the inputs the server has not yet applied.

Each snapshot carries both scores but only the most recent kill for the HUD banner and impact marker. Two kills between snapshots can therefore produce one visual notification, without losing either point.

The [one-to-one networking package](../examples/target-room/net/) has no concept of a player, shot or Godot scene. A duel uses one connection per client. Delaying delivery in one direction is different from delaying the server's simulation: only the former changes which inputs arrive in time. Tests can advance the link clock without sleeping, while the dedicated process runs in real time.

To try a slow link, launch `"$server" 127.0.0.1:47070 --impaired`. This delays server-to-client frames with seeded jitter and a byte-rate cap per peer. It does not delay the simulation clock or simulate packet loss. Because the transport is ordered TCP, delayed frames cannot overtake each other. The graphical playtest uses this mode.

Under sustained mutual fire the snapshots can approach the impaired link's byte-rate cap. If the demonstration starts showing excessive delay, measure queued snapshot age before increasing the simulated bandwidth. Coalescing superseded snapshots is an alternative to retaining the whole FIFO; welcome and other non-snapshot messages must still arrive in order.

## Run the checks

```sh
terrane test examples/target-room/net
terrane test examples/target-room/model
examples/target-room/playtest/test.sh "$project"
# On a graphical display, also play a scored duel and capture both screens:
examples/target-room/playtest/test.sh "$project" --capture /tmp/duel-frames
```

The model tests run the production client prediction against the authority without a display. The playtest starts its own server on an ephemeral loopback port: two headless clients join, a third is refused while both seats are occupied, and the original players can leave and rejoin. The display run checks pointer ownership and interruption, then plays a scored duel and verifies both players observed the hit. Only the shooter needs a display.
