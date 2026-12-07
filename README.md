![Title screen concept: New Game and Quit against a mountain skyline.](docs/assets/main-menu.svg)

`streaky/godot` is for developers who want to write their games in [Terrane](https://github.com/streaky/terrane) and use [Godot](https://godotengine.org/) as the engine. The goal is to let your Terrane program start Godot, load the world, and decide what happens in it. Integration goes both ways: a Godot scene should also be able to call Terrane code when a physics tick arrives, a player presses a button, or a node emits a signal.

> **Design stage.** The API described here is the intended design. There is no installable package or runnable example yet.

## Working with Godot from Terrane

The library aims to cover much of what [godot-rust](https://godot-rust.github.io/) can do, without making game authors write Rust or organize their code around Rust APIs. This includes working with scenes and individual nodes, handling input and signals, placing imported models, setting shader parameters on materials, and playing animations.

Convenience and direct control should work together. For example, you might load a character scene with a single helper, then use the nodes in that same scene to start a walk animation or change a material when the character takes damage. The library provides access to the engine; your game decides what a hit means and how the character reacts.

[Library design: what belongs in `streaky/godot`, and what belongs in a game](docs/library-boundary.md)

## License

[MIT](LICENSE)
