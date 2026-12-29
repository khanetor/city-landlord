pub const board = @import("board.zig");
pub const icons = @import("icons.zig");
pub const themes = @import("themes.zig").all;
pub const Theme = @import("themes.zig").Theme;
const game = @import("game.zig");
pub const Game = game.Game;
pub const Seat = game.Seat;
pub const Trade = game.Trade;
pub const max_players = game.max_players;
pub const hotel = game.hotel;
pub const jail_fine = game.jail_fine;
pub const go_salary = game.go_salary;

test {
    _ = game;
    _ = @import("themes.zig");
}
