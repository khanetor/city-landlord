# City Landlord

A property trading board game for 2 to 6 people or computer players on one machine, with 14 city boards. Written in Zig 0.17 with
[raylib-zig](https://github.com/raylib-zig/raylib-zig).

![A game on the Tokyo board between four computer players](docs/game.webp)

<p>
  <img src="docs/start.webp" width="49%" alt="The start screen, with the cities, the players and their pieces">
  <img src="docs/auction.webp" width="49%" alt="An auction on the Hanoi board, where a person bids against three computer players">
</p>

## Download

Get the file for your computer from the [latest release](https://github.com/khanetor/city-landlord/releases/latest), unpack
it and run `city-landlord`. The macOS build requires Apple silicon and macOS 15 or newer.

The game is not signed, so the first launch is blocked. On macOS, allow it under System Settings > Privacy & Security >
Open Anyway. On Windows, choose More info > Run anyway.

## Build

```
zig build run
zig build test
```

To publish a release, push a version tag: `git tag vX.Y.Z && git push origin vX.Y.Z`.

## Play

Pick a city from the Asia, Europe, or North America row, then choose the number of players. For each player, type a name,
click the piece to change it, and choose Human or Computer. The pieces depend on the city, for example the animals of the
Chinese zodiac. Everyone takes turns on the same computer.

Play with the mouse. Roll with the button under the dice. Space also rolls the dice, and ends the turn. Click a property on the
board to build, sell or mortgage it. When a player does not buy the property they land on, it is auctioned: everyone bids in
turn, whoever passes is out, and the last one left pays their bid.
The activity panel shows only the current turn, with gains, losses and the net cash change. Pass Start or land on a square
that costs you money and you'll hear a short cue. If several cues pile up, the newest take priority.
Use Audio to mute the soundtrack and cues, Fullscreen to fill the screen, or Quit on the start screen to close the game.

### Computer players

A [System One decision model](https://docs.ollama.com/capabilities/decision) chooses the moves of computer players, so a game
with computer players needs one. The simplest way is [Ollama](https://ollama.com) 0.40.4 or newer on the same computer:

```
ollama pull d1:3b
```

The game uses that model at `http://localhost:11434` unless you change it. Open AI settings on the start screen to enter
another server URL, a token if the server needs one, and the model. Click the Model box to choose from the models the server
has; you can also type a name. On Ollama only decision models are listed. The settings are saved in `city-landlord/settings.json`
under `~/Library/Application Support` on macOS, `~/.config` on Linux and `%APPDATA%` on Windows. The token is stored there as
plain text, readable only by your user account on macOS and Linux.

The game sends the server everyone's cash and properties, but not the players' names. If the server stops answering during a
game, the game waits and lets you try again or change the settings.


- `src/game.zig`: rules, with no drawing code
- `src/bot.zig`: the moves a computer player may make, and the question for the model
- `src/systemone.zig`, `src/settings.zig`: requests to the model, and the saved AI settings
- `src/board.zig`: prices, rents and cards
- `src/themes.zig`: cities and country styles
- `src/main.zig`: the start screen and the side panel
- `src/board_view.zig`: the board
- `src/window.zig`: scaling to the window size, and fullscreen
- `src/cityscape.zig`, `src/music.zig`: isometric street illustrations and original music generated in-game
- `src/art.zig`, `src/ui.zig`: icons, patterns, text and buttons
- `src/assets/icons.png`, `src/assets/patterns.png`: picture sheets; `src/icons.zig` and `src/themes.zig` list what is in
  them, in order

To add a city, add an entry to `src/themes.zig` and update the expected city count there. The setup screen has room for
seven cities per continent row. Street illustrations are stylized, not exact depictions of the locations.

Houses are unlimited, and the properties of a player who goes bankrupt to the bank are not auctioned.

City Landlord is an independent game in the tradition of The Landlord's Game (1904). It is not affiliated with or endorsed
by Hasbro.

## Credits

- Icons and playing pieces: Noto Emoji, Apache License 2.0 (`src/assets/NotoEmoji-LICENSE.txt`)
- Font: Fira Sans, SIL Open Font License (`src/assets/FiraSans-OFL.txt`)

## License

Copyright (C) 2026 khanetor <nlhkha@outlook.com>

Licensed under the GNU General Public License v3.0, see `LICENSE`. The font and icons keep their own licenses, noted above.
