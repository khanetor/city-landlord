# Monopoly

A Monopoly game for 2 to 6 people or computer players on one machine, with 15 city boards. Written in Zig 0.17 with
[raylib-zig](https://github.com/raylib-zig/raylib-zig).

## Download

Get the file for your computer from the [latest release](https://github.com/khanetor/monopoly/releases/latest), unpack
it and run `monopoly`. macOS needs version 15 or newer.

The game is not signed, so the first launch is blocked. On macOS, allow it under System Settings > Privacy & Security >
Open Anyway. On Windows, choose More info > Run anyway.

## Build

```
zig build run
zig build test
```

To publish a release, push a version tag: `git tag v0.2.0 && git push origin v0.2.0`.

## Play

Pick a city and players, then play with the mouse. Space rolls the dice and ends the turn. Click a property on the
board to build, sell or mortgage it.

- `src/game.zig`: rules and computer players, with no drawing code
- `src/board.zig`: prices, rents and cards
- `src/themes.zig`: city names and colours; add a city by adding an entry
- `src/main.zig`: the raylib interface

Differences from the official rules: a property nobody buys is not auctioned, and houses are unlimited.

The font is Fira Sans, under the SIL Open Font License (`src/assets/FiraSans-OFL.txt`).

## License

Copyright (C) 2026 khanetor <nlhkha@outlook.com>

Licensed under the GNU General Public License v3.0, see `LICENSE`. The font keeps its own license, noted above.
