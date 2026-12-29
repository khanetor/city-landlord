const std = @import("std");
const rl = @import("raylib");
const rg = @import("raygui");
const rules = @import("rules");
const ui = @import("ui.zig");
const art = @import("art.zig");
const board_view = @import("board_view.zig");
const jev = @import("jev.zig");
const bot_ai = @import("bot_ai.zig");

const Game = rules.Game;
const squares = rules.board.squares;
const themes = rules.themes;
const max_players = rules.max_players;
const text = ui.text;
const button = ui.button;
const ink = ui.ink;

const width = 1280;
const height = 800;
const panel_x = board_view.margin * 2 + board_view.size + 10;
const panel_w = width - panel_x - 20;

const default_names = [max_players][]const u8{ "Player 1", "Player 2", "Player 3", "Player 4", "Player 5", "Player 6" };

const App = struct {
    theme: usize = 0,
    count: usize = 2,
    bots: [max_players]bool = .{ false, true, true, true, true, true },
    /// Use the Systemone model for computer players instead of rule-based heuristics.
    ai_opponents: bool = false,
    /// Typed names, zero-terminated. The running game points into these.
    names: [max_players][16:0]u8 = @splat(@splat(0)),
    avatars: [max_players]art.Icon = .{ .top_hat, .race_car, .dog, .ship, .cat, .boot },
    /// The seat whose name is being typed.
    editing: ?usize = null,
    game: ?Game = null,
    selected: ?u8 = null,
    trade: ?rules.Trade = null,
    confirm_quit: bool = false,
    /// Where each token is drawn while it walks to its real square.
    shown: [max_players]u8 = @splat(0),
    timer: f32 = 0,
    jev_client: ?jev.Client = null,
    allocator: std.mem.Allocator = undefined,

    fn name(app: *const App, seat: usize) []const u8 {
        const typed = std.mem.trim(u8, std.mem.sliceTo(&app.names[seat], 0), " ");
        return if (typed.len > 0) typed else default_names[seat];
    }

    fn start(app: *App, seed: u64) void {
        var seats: [max_players]rules.Seat = undefined;
        for (seats[0..app.count], 0..) |*seat, i| seat.* = .{ .name = app.name(i), .bot = app.bots[i] };
        app.game = .init(&themes[app.theme], seats[0..app.count], seed);
        app.shown = @splat(0);
        app.editing = null;
        app.selected = null;
        app.trade = null;
        app.confirm_quit = false;
    }

    /// Moves a seat on to the next playing piece nobody has.
    fn nextAvatar(app: *App, seat: usize) void {
        var i = @backingInt(app.avatars[seat]);
        while (std.mem.indexOfScalar(art.Icon, &app.avatars, @fromBackingInt(@intCast(i))) != null) i = (i + 1) % art.avatar_count;
        app.avatars[seat] = @fromBackingInt(@intCast(i));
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

    var app: App = .{};
    app.allocator = init.gpa;
    app.jev_client = jev.Client.init(init.gpa, init.io, .{});
    defer if (app.jev_client) |*c| c.deinit();

    while (!rl.windowShouldClose()) {
        try art.useTheme(&themes[app.theme]);
        rl.beginDrawing();
        defer rl.endDrawing();
        if (app.game) |*g| {
            play(&app, g);
        } else {
            var seed: u64 = undefined;
            init.io.random(std.mem.asBytes(&seed));
            setup(&app, seed);
        }
    }
}

fn backdrop(theme: *const rules.Theme) void {
    rl.clearBackground(rl.getColor(theme.style.field));
    art.wallpaper(.init(0, 0, width, height), 48, rl.fade(rl.getColor(theme.style.ornament), 0.35));
}

fn setup(app: *App, seed: u64) void {
    const theme = &themes[app.theme];
    const accent = rl.getColor(theme.accent);
    backdrop(theme);
    rl.drawRectangleRounded(.init(140, 30, 1000, 740), 0.03, 8, rl.getColor(theme.board));
    ui.textCentered("CITY LANDLORD", 140, 48, 1000, 64, accent);
    for ([_]f32{ 230, 330, 950, 1050 }, theme.style.icons) |x, which| art.icon(which, .init(x, 84), 76);

    text("City", .{}, 200, 135, 24, ink);
    for (themes, 0..) |t, i| {
        const x: f32 = @floatFromInt(200 + (i % 5) * 178);
        const y: f32 = @floatFromInt(168 + (i / 5) * 48);
        if (i == app.theme) rl.drawRectangleRec(.init(x - 4, y - 4, 176, 44), accent);
        if (button(true, x, y, 168, "{s}", .{t.name})) app.theme = i;
    }

    text("Players", .{}, 200, 335, 24, ink);
    for (2..max_players + 1) |n| {
        const x: f32 = @floatFromInt(300 + (n - 2) * 70);
        if (n == app.count) rl.drawRectangleRec(.init(x - 4, 326, 68, 44), accent);
        if (button(true, x, 330, 60, "{d}", .{n})) app.count = n;
    }
    text("Click a piece to change it. All players take turns on this computer.", .{}, 200, 388, 18, ink);
    for (0..app.count) |i| drawSeat(app, i, @floatFromInt(200 + (i % 2) * 455), @floatFromInt(425 + (i / 2) * 72));

    if (button(true, 200, 640, 280, "{s}", .{if (app.ai_opponents) "AI: Systemone model" else "AI: simple rules"})) {
        app.ai_opponents = !app.ai_opponents;
    }
    if (app.ai_opponents) {
        text("Model: {s}  Endpoint: {s}", .{ jev.default_model, jev.default_endpoint }, 500, 648, 14, ink);
    }

    if (button(true, 540, 690, 200, "Start game", .{})) app.start(seed);
}

fn drawSeat(app: *App, i: usize, x: f32, y: f32) void {
    const center: rl.Vector2 = .init(x + 28, y + 18);
    const hovered = rl.checkCollisionPointCircle(rl.getMousePosition(), center, 28);
    art.token(i, app.avatars[i], center, if (hovered) 30 else 28);
    if (hovered and rl.isMouseButtonPressed(.left)) app.nextAvatar(i);

    const editing = app.editing == i;
    if (rg.textBox(.init(x + 68, y, 210, 36), &app.names[i], editing)) app.editing = if (editing) null else i;
    if (!editing and app.names[i][0] == 0) text("{s}", .{default_names[i]}, x + 76, y + 9, 18, rl.fade(ink, 0.55));
    if (button(true, x + 288, y, 122, "{s}", .{if (app.bots[i]) "Computer" else "Human"})) app.bots[i] = !app.bots[i];
}

fn play(app: *App, g: *Game) void {
    app.timer += rl.getFrameTime();
    const walking = walkTokens(app, g);
    backdrop(g.theme);

    var picked: [40]bool = @splat(false);
    if (app.trade) |t| picked = t.lots else if (app.selected) |sq| picked[sq] = true;
    const hovered = board_view.draw(g, .{ .avatars = &app.avatars, .shown = &app.shown, .picked = picked });
    if (hovered) |sq| if (rl.isMouseButtonPressed(.left)) {
        if (app.trade) |*t| {
            if (g.tradable(sq, t.to)) t.lots[sq] = !t.lots[sq];
        } else app.selected = if (squares[sq].ownable()) sq else null;
    };

    rl.drawRectangleRounded(.init(panel_x - 10, board_view.margin, panel_w + 20, board_view.size), 0.03, 8, rl.getColor(g.theme.board));
    drawPlayers(app, g);
    drawActions(app, g, walking);
}

fn walkTokens(app: *App, g: *const Game) bool {
    var walking = false;
    for (app.shown[0..g.count], g.players[0..g.count]) |*shown, p| {
        if (shown.* == p.pos) continue;
        walking = true;
        if (app.timer < 0.07) continue;
        const ahead = (p.pos + 40 - shown.*) % 40;
        shown.* = if (p.jail_turn > 0) p.pos else if (ahead == 37) shown.* - 1 else (shown.* + 1) % 40;
    }
    if (walking and app.timer >= 0.07) app.timer = 0;
    return walking;
}

fn drawPlayers(app: *const App, g: *const Game) void {
    for (g.players[0..g.count], 0..) |p, i| {
        const y: f32 = @floatFromInt(board_view.margin + 12 + i * 40);
        if (i == g.current) rl.drawRectangleRounded(.init(panel_x, y - 2, panel_w, 38), 0.3, 6, rl.fade(rl.getColor(g.theme.accent), 0.25));
        art.token(i, app.avatars[i], .init(panel_x + 22, y + 17), 16);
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

    if (button(true, x, 744, half, "{s}", .{if (app.confirm_quit) "Really quit this game?" else "Quit to menu"})) {
        if (app.confirm_quit) {
            app.game = null;
            return;
        }
        app.confirm_quit = true;
    } else if (!rl.checkCollisionPointRec(rl.getMousePosition(), .init(x, 744, half, 36))) app.confirm_quit = false;

    if (g.phase == .over) {
        ui.textFit("The winner is", x, actions_y, panel_w, 24, ink);
        art.token(g.current, app.avatars[g.current], .init(x + 40, actions_y + 80), 38);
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
        if (app.ai_opponents and app.jev_client != null) {
            bot_ai.step(g, &app.jev_client.?, app.allocator);
        } else {
            g.botStep();
        }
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
                if (button(true, x, y, half, "Roll dice (Space)", .{}) or space) {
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
                if (button(g.canBuy(), x, y, half, "Buy for {s}{d}", .{ cur, squares[g.me().pos].price })) return g.buy();
                if (button(true, x + half + 10, y, half, "Do not buy", .{})) return g.decline();
            },
            .done => if (button(true, x, y, half, "End turn (Space)", .{}) or space) return g.endTurn(),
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
            art.photo(s.index, .init(x + 250, top + 44, panel_w - 250, 132));
            ui.textFit("The full colour group doubles the first rent.", x + 12, top + 178, 230, 13, ink);
            ui.textFit(g.theme.photo_credits[s.index], x + 250, top + 178, panel_w - 250, 11, ink);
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

test "changing a piece skips the ones already taken" {
    var app: App = .{};
    app.nextAvatar(0);
    try std.testing.expectEqual(.penguin, app.avatars[0]);
    app.nextAvatar(1);
    try std.testing.expectEqual(.duck, app.avatars[1]);
}

test "blank names fall back to the seat number" {
    var app: App = .{};
    app.names[0][0..2].* = "  ".*;
    app.names[1][0..4].* = "Kha ".*;
    try std.testing.expectEqualStrings("Player 1", app.name(0));
    try std.testing.expectEqualStrings("Kha", app.name(1));
}
