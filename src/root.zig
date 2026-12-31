pub const board = @import("board.zig");
pub const icons = @import("icons.zig");
pub const themes = @import("themes.zig").all;
pub const Theme = @import("themes.zig").Theme;
pub const Continent = @import("themes.zig").Continent;
pub const Pattern = @import("themes.zig").Style.Pattern;
const game = @import("game.zig");
pub const bot = @import("bot.zig");
pub const Game = game.Game;
pub const Seat = game.Seat;
pub const Trade = game.Trade;
pub const Player = game.Player;
pub const Line = game.Line;
pub const min_raise = game.min_raise;
pub const max_players = game.max_players;
pub const hotel = game.hotel;
pub const jail_fine = game.jail_fine;
pub const salary = game.salary;

test {
    _ = game;
    _ = bot;
    _ = @import("themes.zig");
}
