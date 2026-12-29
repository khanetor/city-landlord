# City Landlord

A property trading board game for 2 to 6 people or computer players on one machine, with 15 city boards. Written in Zig 0.17 with
[raylib-zig](https://github.com/raylib-zig/raylib-zig).

## Download

Get the file for your computer from the [latest release](https://github.com/khanetor/city-landlord/releases/latest), unpack
it and run `city-landlord`. macOS needs version 15 or newer.

The game is not signed, so the first launch is blocked. On macOS, allow it under System Settings > Privacy & Security >
Open Anyway. On Windows, choose More info > Run anyway.

## Build

```
zig build run
zig build test
```

To publish a release, push a version tag: `git tag vX.Y.Z && git push origin vX.Y.Z`.

## Play

Pick a city and the number of players. For each player, type a name, click the piece to change it, and choose Human or
Computer. The pieces depend on the city, for example the animals of the Chinese zodiac. Everyone takes turns on the same
computer.

Play with the mouse. Space rolls the dice and ends the turn. Click a property on the board to build, sell or mortgage it.

- `src/game.zig`: rules and computer players, with no drawing code
- `src/board.zig`: prices, rents and cards
- `src/themes.zig`: cities and country styles
- `src/main.zig`: the start screen and the side panel
- `src/board_view.zig`: the board
- `src/art.zig`, `src/ui.zig`: pictures, text and buttons
- `tools/art.py`: builds the pictures in `src/assets`; run it with [uv](https://docs.astral.sh/uv/)

To add a city, add 22 photos to `tools/photos.csv`, run `uv run tools/art.py photos`, and add an entry to
`src/themes.zig`.

A property nobody buys is not auctioned, and houses are unlimited.

City Landlord is an independent game in the tradition of The Landlord's Game (1904). It is not affiliated with or endorsed
by Hasbro.

## Credits

- Street photos: Wikimedia Commons, each under its own free licence, listed in [PHOTO-CREDITS.md](PHOTO-CREDITS.md)
- Icons and playing pieces: Noto Emoji, Apache License 2.0 (`src/assets/NotoEmoji-LICENSE.txt`)
- Font: Fira Sans, SIL Open Font License (`src/assets/FiraSans-OFL.txt`)

## License

Copyright (C) 2026 khanetor <nlhkha@outlook.com>

Licensed under the GNU General Public License v3.0, see `LICENSE`. The font, icons and photos keep their own licenses, noted above.
