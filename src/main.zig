const std = @import("std");
const rl = @import("raylib");
const rules = @import("rules");
const ui = @import("ui.zig");
const art = @import("art.zig");
const board_view = @import("board_view.zig");
const cityscape = @import("cityscape.zig");
const Music = @import("music.zig").Music;

const Game = rules.Game;
const squares = rules.board.squares;
const themes = rules.themes;
const max_players = rules.max_players;
const text = ui.text;
const button = ui.button;
const styledButton = ui.styledButton;
const ink = ui.ink;

const width = 1280;
const height = 800;
const panel_x = board_view.margin * 2 + board_view.size + 10;
const panel_w = width - panel_x - 20;

const city_rows = [_]struct { continent: rules.Continent, label: []const u8 }{
    .{ .continent = .asia, .label = "Asia" },
    .{ .continent = .europe, .label = "Europe" },
    .{ .continent = .north_america, .label = "North America" },
};
const city_columns = 7;

const default_names = [max_players][]const u8{ "Player 1", "Player 2", "Player 3", "Player 4", "Player 5", "Player 6" };

const App = struct {
    theme: usize = 0,
    count: usize = 2,
    bots: [max_players]bool = .{ false, true, true, true, true, true },
    /// Typed names, zero-terminated. The running game points into these.
    names: [max_players][16:0]u8 = @splat(@splat(0)),
    /// Positions in the city's piece set, so everyone's piece follows when the city changes.
    pieces: [max_players]u8 = .{ 0, 1, 2, 3, 4, 5 },
    /// The seat whose name is being typed.
    editing: ?usize = null,
    game: ?Game = null,
    selected: ?u8 = null,
    trade: ?rules.Trade = null,
    confirm_quit: bool = false,
    /// Where each token is drawn while it walks to its real square.
    shown: [max_players]u8 = @splat(0),
    move_index: usize = 0,
    move_revision: usize = 0,
    timer: f32 = 0,
    music: Music = .{},

    fn name(app: *const App, seat: usize) []const u8 {
        const typed = std.mem.trim(u8, std.mem.sliceTo(&app.names[seat], 0), " ");
        return if (typed.len > 0) typed else default_names[seat];
    }

    fn start(app: *App, seed: u64) void {
        var seats: [max_players]rules.Seat = undefined;
        for (seats[0..app.count], 0..) |*seat, i| seat.* = .{ .name = app.name(i), .bot = app.bots[i] };
        app.game = .init(&themes[app.theme], seats[0..app.count], seed);
        app.shown = @splat(0);
        app.move_index = 0;
        app.move_revision = 0;
        app.editing = null;
        app.selected = null;
        app.trade = null;
        app.confirm_quit = false;
    }

    /// Moves a seat on to the next playing piece nobody has.
    fn nextPiece(app: *App, seat: usize) void {
        var i = app.pieces[seat];
        while (std.mem.indexOfScalar(u8, &app.pieces, i) != null) i = (i + 1) % 12;
        app.pieces[seat] = i;
    }

    fn piece(app: *const App, seat: usize) art.Icon {
        return themes[app.theme].style.pieces.icons[app.pieces[seat]];
    }
};

pub fn main(init: std.process.Init) !void {
    rl.setConfigFlags(.{ .window_highdpi = true, .msaa_4x_hint = true, .vsync_hint = true });
    rl.initWindow(width, height, "City Landlord");
    defer rl.closeWindow();
    rl.setExitKey(.null);
    rl.setTargetFPS(60);
    try ui.init();
    defer ui.deinit();
    try art.init();
    defer art.deinit();

    var app: App = .{ .music = .init() };
    defer app.music.deinit();
    while (!rl.windowShouldClose()) {
        try art.useTheme(&themes[app.theme]);
        app.music.update(&themes[app.theme]);
        rl.beginDrawing();
        defer rl.endDrawing();
        if (app.game) |*g| {
            play(&app, g);
        } else {
            var seed: u64 = undefined;
            init.io.random(std.mem.asBytes(&seed));
            if (setup(&app, seed)) break;
        }
    }
}

fn backdrop(theme: *const rules.Theme) void {
    rl.clearBackground(rl.getColor(theme.style.field));
    art.wallpaper(.init(0, 0, width, height), 48, rl.fade(rl.getColor(theme.style.ornament), 0.35));
}

fn setup(app: *App, seed: u64) bool {
    const theme = &themes[app.theme];
    backdrop(theme);
    rl.drawRectangleRounded(.init(135, 32, 1010, 744), 0.06, 12, ui.outline);
    rl.drawRectangleRounded(.init(140, 30, 1000, 736), 0.055, 12, rl.getColor(theme.board));
    rl.drawRectangleRounded(.init(168, 47, 944, 82), 0.52, 12, ui.outline);
    rl.drawRectangleRounded(.init(171, 49, 938, 73), 0.48, 12, rl.colorLerp(rl.getColor(theme.style.field), ui.outline, 0.65));
    art.wallpaper(.init(382, 54, 516, 61), 34, rl.fade(rl.getColor(theme.style.ornament), 0.14));
    ui.textCentered("CITY LANDLORD", 382, 56, 516, 54, ui.outline);
    ui.textCentered("CITY LANDLORD", 382, 51, 516, 54, rl.getColor(0xffe28aff));
    for ([_]f32{ 223, 309, 971, 1057 }, theme.style.icons) |x, which| art.icon(which, .init(x, 85), 60);

    text("Choose a city", .{}, 200, 144, 23, ink);
    for (city_rows, 0..) |row, line| {
        const y: f32 = @floatFromInt(177 + line * 48);
        rl.drawRectangleRounded(.init(190, y - 4, 900, 44), 0.45, 8, rl.fade(ui.outline, 0.08));
        ui.textFit(row.label, 202, y + 8, 116, 18, ink);
        const pitch = @divTrunc(764, city_columns);
        var col: usize = 0;
        for (themes, 0..) |t, i| {
            if (t.style.continent != row.continent) continue;
            const x: f32 = @floatFromInt(324 + col * pitch);
            if (styledButton(if (i == app.theme) .selected else .neutral, true, x, y, pitch - 6, "{s}", .{t.name})) app.theme = i;
            col += 1;
        }
    }

    text("Players", .{}, 200, 335, 24, ink);
    for (2..max_players + 1) |n| {
        const x: f32 = @floatFromInt(300 + (n - 2) * 70);
        if (styledButton(if (n == app.count) .selected else .neutral, true, x, 330, 60, "{d}", .{n})) app.count = n;
    }
    text("Pieces: {s}. Click a piece to change it. Everyone takes turns on this computer.", .{theme.style.pieces.name}, 200, 388, 18, ink);
    for (0..app.count) |i| drawSeat(app, i, @floatFromInt(200 + (i % 2) * 455), @floatFromInt(425 + (i / 2) * 72));

    musicButton(&app.music, 200, 690, 200);
    if (styledButton(.primary, true, 540, 690, 200, "Start game", .{})) app.start(seed);
    return styledButton(.danger, true, 880, 690, 200, "Quit", .{});
}

fn musicButton(music: *Music, x: f32, y: f32, w: f32) void {
    const limited = music.cues[0] == null or music.cues[1] == null or (music.theme != null and music.sound == null);
    const label = if (!music.ready) "Audio unavailable" else if (music.muted) "Audio: off" else if (limited) "Audio: limited" else "Audio: on";
    if (button(music.ready, x, y, w, "{s}", .{label})) music.toggle();
}

fn drawSeat(app: *App, i: usize, x: f32, y: f32) void {
    rl.drawRectangleRounded(.init(x - 7, y - 12, 427, 60), 0.48, 8, rl.fade(ui.outline, 0.08));
    const center: rl.Vector2 = .init(x + 28, y + 18);
    const hovered = rl.checkCollisionPointCircle(rl.getMousePosition(), center, 28);
    art.token(i, app.piece(i), center, if (hovered) 30 else 28);
    if (hovered and rl.isMouseButtonPressed(.left)) app.nextPiece(i);

    const editing = app.editing == i;
    if (ui.nameBox(.init(x + 68, y, 210, 36), &app.names[i], editing)) app.editing = if (editing) null else i;
    if (!editing and app.names[i][0] == 0) text("{s}", .{default_names[i]}, x + 78, y + 9, 18, rl.fade(ink, 0.55));
    if (styledButton(if (app.bots[i]) .neutral else .selected, true, x + 288, y, 122, "{s}", .{if (app.bots[i]) "Computer" else "Human"})) app.bots[i] = !app.bots[i];
}

fn play(app: *App, g: *Game) void {
    app.timer += rl.getFrameTime();
    const walking = walkTokens(app, g);
    backdrop(g.theme);

    var picked: [40]bool = @splat(false);
    if (app.trade) |t| picked = t.lots else if (app.selected) |sq| picked[sq] = true;
    var pieces: [max_players]art.Icon = undefined;
    for (&pieces, 0..) |*piece, i| piece.* = app.piece(i);
    const hovered = board_view.draw(g, .{ .pieces = pieces, .shown = &app.shown, .picked = picked });
    if (hovered) |sq| if (rl.isMouseButtonPressed(.left)) {
        if (app.trade) |*t| {
            if (g.tradable(sq, t.to)) t.lots[sq] = !t.lots[sq];
        } else app.selected = if (squares[sq].ownable()) sq else null;
    };

    rl.drawRectangleRounded(.init(panel_x - 10, board_view.margin, panel_w + 20, board_view.size), 0.03, 8, rl.getColor(g.theme.board));
    drawPlayers(app, g);
    if (!walking) {
        g.move_count = 0;
        app.move_index = 0;
    }
    const revision = g.log_revision;
    drawActions(app, g, walking);
    if (app.game != null and revision != g.log_revision) {
        app.move_revision = revision;
        playCues(app, g);
    }
}

fn playCues(app: *App, g: *const Game) void {
    for (g.activitySince(app.move_revision)) |entry| {
        if (entry.move_count == app.move_index) app.music.cashChange(entry.cash_change);
    }
}

fn walkTokens(app: *App, g: *const Game) bool {
    if (app.move_index == g.move_count) return false;
    if (app.timer < 0.07) return true;
    app.timer = 0;
    const move = g.moves[app.move_index];
    const shown = &app.shown[g.current];
    shown.* = switch (move.kind) {
        .forward => (shown.* + 1) % 40,
        .backward => (shown.* + 39) % 40,
        .jump => move.square,
    };
    if (shown.* == move.square) {
        app.move_index += 1;
        playCues(app, g);
    }
    return true;
}

fn drawPlayers(app: *const App, g: *const Game) void {
    for (g.players[0..g.count], 0..) |p, i| {
        const y: f32 = @floatFromInt(board_view.margin + 12 + i * 40);
        if (i == g.current) rl.drawRectangleRounded(.init(panel_x, y - 2, panel_w, 38), 0.3, 6, rl.fade(rl.getColor(g.theme.accent), 0.25));
        art.token(i, app.piece(i), .init(panel_x + 22, y + 17), 16);
        ui.textFit(p.name, panel_x + 46, y + 7, 160, 20, ink);
        if (p.bot) art.icon(.robot, .init(panel_x + 224, y + 17), 24);
        if (p.bankrupt) {
            text("Bankrupt", .{}, panel_x + 250, y + 7, 20, ink);
        } else {
            text("{s}{d}", .{ g.theme.currency, p.cash }, panel_x + 250, y + 7, 20, if (p.cash < 0) .red else ink);
            if (p.jail_turn > 0) text("In jail", .{}, panel_x + 370, y + 8, 17, ink);
        }
    }
}

const actions_y = 265;

fn drawActions(app: *App, g: *Game, walking: bool) void {
    const cur = g.theme.currency;
    const x = panel_x;
    const half = (panel_w - 10) / 2;

    musicButton(&app.music, x + half + 10, 744, half);
    if (styledButton(if (app.confirm_quit) .danger else .neutral, true, x, 744, half, "{s}", .{if (app.confirm_quit) "Really quit this game?" else "Quit to menu"})) {
        if (app.confirm_quit) {
            app.game = null;
            return;
        }
        app.confirm_quit = true;
    } else if (!rl.checkCollisionPointRec(rl.getMousePosition(), .init(x, 744, half, 36))) app.confirm_quit = false;

    if (g.phase == .over) {
        ui.textFit("The winner is", x, actions_y, panel_w, 24, ink);
        art.token(g.current, app.piece(g.current), .init(x + 40, actions_y + 80), 38);
        ui.textFit(g.me().name, x + 95, actions_y + 55, panel_w - 100, 48, rl.getColor(g.theme.accent));
        return;
    }
    if (g.offer) |t| {
        const sq: u8 = @intCast(std.mem.indexOfScalar(bool, &t.lots, true).?);
        text("{s}, a trade offer for you", .{g.players[t.to].name}, x, actions_y, 24, ink);
        text("{s} pays {s}{d} for {s}", .{ g.me().name, cur, t.cash, g.squareName(sq) }, x, actions_y + 32, 20, ink);
        if (button(true, x, actions_y + 70, half, "Accept", .{})) g.answerOffer(true) else if (button(true, x + half + 10, actions_y + 70, half, "Decline", .{})) g.answerOffer(false);
        return;
    }
    if (app.trade != null) return drawTrade(app, g);

    const bot = g.me().bot;
    if (bot and !walking and app.timer > 0.7) {
        app.timer = 0;
        g.botStep();
        return;
    }
    const can_act = !bot and !walking;

    text("{s}'s turn", .{g.me().name}, x, actions_y, 26, ink);
    if (can_act) {
        const space = rl.isKeyPressed(.space);
        const y = actions_y + 40;
        if (g.me().cash < 0) {
            text("You owe {s}{d}. Sell, mortgage or trade to pay.", .{ cur, -g.me().cash }, x, y, 18, .red);
            if (button(g.canGoBankrupt(), x, y + 30, half, "Declare bankruptcy", .{})) return g.goBankrupt();
        } else switch (g.phase) {
            .roll => {
                if (styledButton(.primary, true, x, y, half, "Roll dice (Space)", .{}) or space) {
                    g.roll();
                    if (g.phase == .buy) app.selected = g.me().pos;
                    return;
                }
                if (g.me().jail_turn > 0) {
                    if (button(g.canPayFine(), x + half + 10, y, half, "Pay {s}{d} fine", .{ cur, rules.jail_fine })) g.payFine();
                    if (button(g.canUseJailCard(), x + half + 10, y + 42, half, "Use jail card", .{})) g.useJailCard();
                }
            },
            .buy => {
                if (styledButton(.primary, g.canBuy(), x, y, half, "Buy for {s}{d}", .{ cur, squares[g.me().pos].price })) return g.buy();
                if (button(true, x + half + 10, y, half, "Do not buy", .{})) return g.decline();
            },
            .done => if (styledButton(.primary, true, x, y, half, "End turn (Space)", .{}) or space) return g.endTurn(),
            .over => unreachable,
        }
        if (button(true, x, y + 84, half, "Trade...", .{})) {
            var to = (g.current + 1) % g.count;
            while (g.players[to].bankrupt) to = (to + 1) % g.count;
            app.trade = .{ .to = to };
            return;
        }
    }
    if (app.selected) |sq| drawDeed(g, sq, can_act) else text("Click a property to see its details.", .{}, x, 450, 18, ink);
}

fn drawDeed(g: *Game, sq: u8, can_act: bool) void {
    const s = squares[sq];
    const lot = g.lots[sq];
    const cur = g.theme.currency;
    const x = panel_x;
    const top = 440;
    const half = (panel_w - 10) / 2;

    rl.drawRectangleRec(.init(x, top, panel_w, 36), if (s.kind == .street) ui.group_colors[s.group] else .light_gray);
    rl.drawRectangleRec(.init(x + 4, top + 4, panel_w - 8, 28), .white);
    ui.textFit(g.squareName(sq), x + 12, top + 7, 220, 22, ink);
    if (lot.owner) |o| {
        text("{s}{s}", .{ g.players[o].name, if (lot.mortgaged) ", mortgaged" else "" }, x + 250, top + 9, 18, ink);
    } else text("Price {s}{d}", .{ cur, s.price }, x + 250, top + 9, 18, ink);

    switch (s.kind) {
        .street => {
            const labels = [_][]const u8{ "Rent, no houses", "With 1 house", "With 2 houses", "With 3 houses", "With 4 houses", "With a hotel" };
            for (s.rent, labels, 0..) |amount, label, i| {
                const y: f32 = @floatFromInt(top + 44 + i * 22);
                text("{s}", .{label}, x + 12, y, 17, ink);
                text("{s}{d}", .{ cur, amount }, x + 160, y, 17, ink);
            }
            cityscape.draw(g.theme, s.index, .init(x + 250, top + 44, panel_w - 250, 146));
            ui.textFit("The full colour group doubles the first rent.", x + 12, top + 178, 230, 13, ink);
        },
        .station => text("Rent is {s}25, doubled for each further station owned.", .{cur}, x + 12, top + 46, 17, ink),
        else => text("Rent is 4x the dice, or 10x with both utilities.", .{}, x + 12, top + 46, 17, ink),
    }

    if (!can_act or lot.owner != g.current) return;
    if (s.kind == .street) {
        if (button(g.canBuild(sq), x, top + 200, half, "Build ({s}{d})", .{ cur, s.house_cost })) g.build(sq);
        if (button(g.canSell(sq), x + half + 10, top + 200, half, "Sell building ({s}{d})", .{ cur, @divExact(s.house_cost, 2) })) g.sell(sq);
    }
    if (lot.mortgaged) {
        if (button(g.canRedeem(sq), x, top + 244, half, "Pay off ({s}{d})", .{ cur, Game.redeemCost(sq) })) g.redeem(sq);
    } else if (button(g.canMortgage(sq), x, top + 244, half, "Mortgage ({s}{d})", .{ cur, @divExact(s.price, 2) })) g.mortgage(sq);
}

fn drawTrade(app: *App, g: *Game) void {
    const t = &app.trade.?;
    const cur = g.theme.currency;
    const x = panel_x;
    const half = (panel_w - 10) / 2;

    text("Trade", .{}, x, actions_y, 26, ink);
    if (button(true, x + half + 10, actions_y - 4, half, "With {s} (change)", .{g.players[t.to].name})) {
        var to = (t.to + 1) % g.count;
        while (to == g.current or g.players[to].bankrupt) to = (to + 1) % g.count;
        t.* = .{ .to = to };
    }
    text("Click properties on the board to add or remove them.", .{}, x, actions_y + 40, 17, ink);

    var y: [2]f32 = .{ actions_y + 92, actions_y + 92 };
    text("{s} gives", .{g.me().name}, x, actions_y + 66, 19, ink);
    text("{s} gives", .{g.players[t.to].name}, x + half + 10, actions_y + 66, 19, ink);
    for (t.lots, 0..) |selected, sq| if (selected) {
        const side: usize = @intFromBool(g.lots[sq].owner == t.to);
        text("{s}", .{g.squareName(@intCast(sq))}, if (side == 0) x else x + half + 10, y[side], 15, ink);
        y[side] += 17;
    };
    if (t.cash != 0) {
        const side: usize = @intFromBool(t.cash < 0);
        text("{s}{d}", .{ cur, @abs(t.cash) }, if (side == 0) x else x + half + 10, y[side], 17, ink);
    }

    text("Cash", .{}, x, 610, 19, ink);
    for ([_]i32{ -100, -10, 10, 100 }, 0..) |step, i| {
        const bx: f32 = x + 60 + @as(f32, @floatFromInt(i)) * 90;
        if (button(true, bx, 602, 80, "{s}{d}", .{ if (step > 0) "+" else "", step })) t.cash += step;
    }

    const ok = g.canTrade(t.*);
    if (g.players[t.to].bot) {
        const accepts = ok and g.botAccepts(t.*);
        if (ok) text("{s} {s}.", .{ g.players[t.to].name, if (accepts) "accepts this deal" else "wants a better deal" }, x, 654, 18, ink);
        if (button(accepts, x, 686, half, "Make trade", .{})) {
            g.trade(t.*);
            app.trade = null;
            return;
        }
    } else {
        text("{s} must agree before you press the button.", .{g.players[t.to].name}, x, 654, 18, ink);
        if (button(ok, x, 686, half, "Both agree", .{})) {
            g.trade(t.*);
            app.trade = null;
            return;
        }
    }
    if (button(true, x + half + 10, 686, half, "Cancel", .{})) app.trade = null;
}

test {
    _ = cityscape;
    _ = @import("music.zig");
}

test "every city appears once and fits in its continent row" {
    for (city_rows) |row| {
        var count: usize = 0;
        for (themes) |theme| {
            if (theme.style.continent == row.continent) count += 1;
        }
        try std.testing.expect(count > 0 and count <= city_columns);
    }
    for (themes) |theme| {
        var count: usize = 0;
        for (city_rows) |row| {
            if (theme.style.continent == row.continent) count += 1;
        }
        try std.testing.expectEqual(1, count);
    }
}

test "token walks to the landed square before following a backward card" {
    var app: App = .{};
    app.start(0);
    const g = &app.game.?;
    app.shown[0] = 34;
    g.moves[0] = .{ .square = 36, .kind = .forward };
    g.moves[1] = .{ .square = 33, .kind = .backward };
    g.move_count = 2;
    for ([_]u8{ 35, 36, 35, 34, 33 }) |square| {
        app.timer = 1;
        try std.testing.expect(walkTokens(&app, g));
        try std.testing.expectEqual(square, app.shown[0]);
    }
    try std.testing.expect(!walkTokens(&app, g));
}

test "a forward card walks through Start rather than stepping backward" {
    var app: App = .{};
    app.start(0);
    const g = &app.game.?;
    app.shown[0] = 39;
    g.moves[0] = .{ .square = 0, .kind = .forward };
    g.moves[1] = .{ .square = 38, .kind = .forward };
    g.move_count = 2;
    for (0..39) |i| {
        app.timer = 1;
        try std.testing.expect(walkTokens(&app, g));
        try std.testing.expectEqual(i, app.shown[0]);
    }
    try std.testing.expect(!walkTokens(&app, g));
}

test "changing a piece skips the ones already taken" {
    var app: App = .{};
    app.nextPiece(0);
    try std.testing.expectEqual(6, app.pieces[0]);
    app.pieces[1] = 11;
    app.nextPiece(1);
    try std.testing.expectEqual(0, app.pieces[1]);
}

test "blank names fall back to the seat number" {
    var app: App = .{};
    app.names[0][0..2].* = "  ".*;
    app.names[1][0..4].* = "Kha ".*;
    try std.testing.expectEqualStrings("Player 1", app.name(0));
    try std.testing.expectEqualStrings("Kha", app.name(1));
}
