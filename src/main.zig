const std = @import("std");
const rl = @import("raylib");
const rg = @import("raygui");
const monopoly = @import("monopoly");

const Game = monopoly.Game;
const squares = monopoly.board.squares;
const themes = monopoly.themes;
const max_players = monopoly.max_players;

const width = 1280;
const height = 800;
const margin = 10;
const corner = 102;
const tile = 64;
const board_size = 2 * corner + 9 * tile;
const panel_x = board_size + 2 * margin + 10;
const panel_w = width - panel_x - 20;

const ink: rl.Color = .init(30, 30, 36, 255);
const group_colors = [8]rl.Color{
    .init(140, 84, 56, 255),  .init(150, 210, 240, 255),
    .init(214, 60, 146, 255), .init(242, 146, 32, 255),
    .init(222, 40, 40, 255),  .init(250, 220, 40, 255),
    .init(30, 160, 84, 255),  .init(24, 84, 170, 255),
};
const player_colors = [max_players]rl.Color{
    .init(196, 30, 58, 255),  .init(20, 90, 190, 255),
    .init(20, 130, 70, 255),  .init(190, 100, 0, 255),
    .init(120, 50, 160, 255), .init(60, 60, 60, 255),
};

var font: rl.Font = undefined;

const App = struct {
    theme: usize = 0,
    count: usize = 2,
    bots: [max_players]bool = .{ false, true, true, true, true, true },
    game: ?Game = null,
    selected: ?u8 = null,
    trade: ?monopoly.Trade = null,
    confirm_quit: bool = false,
    /// Where each token is drawn while it walks to its real square.
    shown: [max_players]u8 = @splat(0),
    timer: f32 = 0,
};

pub fn main(init: std.process.Init) !void {
    rl.setConfigFlags(.{ .window_highdpi = true, .msaa_4x_hint = true, .vsync_hint = true });
    rl.initWindow(width, height, "Monopoly");
    defer rl.closeWindow();
    rl.setExitKey(.null);
    rl.setTargetFPS(60);

    const codepoints = comptime blk: {
        var list: [95 + 6]i32 = undefined;
        for (list[0..95], 32..) |*c, i| c.* = i;
        list[95..].* = .{ '€', '₫', '¥', '฿', '₴', 'č' };
        break :blk list;
    };
    font = try rl.loadFontFromMemory(".ttf", @embedFile("assets/FiraSans-Medium.ttf"), 96, &codepoints);
    defer rl.unloadFont(font);
    rl.genTextureMipmaps(&font.texture);
    rl.setTextureFilter(font.texture, .trilinear);
    rg.setFont(font);
    rg.setStyle(.default, .text_size, 18);
    rg.setStyle(.default, .text_spacing, 0);
    // raygui's default grey text on grey buttons looks disabled.
    rg.setStyle(.default, .base_color_normal, @bitCast(@as(u32, 0xFFFFFFFF)));
    rg.setStyle(.default, .text_color_normal, @bitCast(@as(u32, 0x1E1E24FF)));
    rg.setStyle(.default, .text_color_focused, @bitCast(@as(u32, 0x1E1E24FF)));
    rg.setStyle(.default, .text_color_pressed, @bitCast(@as(u32, 0x1E1E24FF)));

    var app: App = .{};
    while (!rl.windowShouldClose()) {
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

fn text(comptime fmt: []const u8, args: anytype, x: f32, y: f32, size: f32, color: rl.Color) void {
    var buf: [192]u8 = undefined;
    const s = std.fmt.bufPrintSentinel(&buf, fmt, args, 0) catch return;
    rl.drawTextEx(font, s, .init(x, y), size, 0, color);
}

fn textWidth(s: []const u8, size: f32) f32 {
    var buf: [192]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{s}, 0) catch return 0;
    return rl.measureTextEx(font, z, size, 0).x;
}

fn textCentered(s: []const u8, x: f32, y: f32, w: f32, size: f32, color: rl.Color) void {
    text("{s}", .{s}, x + (w - textWidth(s, size)) / 2, y, size, color);
}

/// One word group per line, shrinking the text when a single word is too wide.
fn textWrapped(s: []const u8, x: f32, top: f32, w: f32, max_size: f32) void {
    var size = max_size;
    var words = std.mem.tokenizeScalar(u8, s, ' ');
    while (words.next()) |word| size = @min(size, max_size * w / textWidth(word, max_size));
    var y = top;
    var rest = s;
    while (rest.len > 0) {
        var end = rest.len;
        while (textWidth(rest[0..end], size) > w + 0.5) end = std.mem.lastIndexOfScalar(u8, rest[0..end], ' ') orelse break;
        textCentered(rest[0..end], x, y, w, size, ink);
        y += size;
        rest = std.mem.trimStart(u8, rest[end..], " ");
    }
}

fn button(enabled: bool, x: f32, y: f32, w: f32, comptime fmt: []const u8, args: anytype) bool {
    var buf: [96]u8 = undefined;
    const s = std.fmt.bufPrintSentinel(&buf, fmt, args, 0) catch return false;
    if (!enabled) rg.disable();
    defer rg.enable();
    return rg.button(.init(x, y, w, 36), s);
}

fn setup(app: *App, seed: u64) void {
    const theme = &themes[app.theme];
    rl.clearBackground(rl.getColor(theme.background));
    rl.drawRectangleRounded(.init(140, 40, 1000, 720), 0.03, 8, rl.getColor(theme.board));
    textCentered("MONOPOLY", 140, 60, 1000, 64, rl.getColor(theme.accent));

    text("City", .{}, 200, 150, 24, ink);
    for (themes, 0..) |t, i| {
        const x: f32 = @floatFromInt(200 + (i % 5) * 178);
        const y: f32 = @floatFromInt(185 + (i / 5) * 50);
        if (i == app.theme) rl.drawRectangleRec(.init(x - 4, y - 4, 176, 44), rl.getColor(theme.accent));
        if (button(true, x, y, 168, "{s}", .{t.name})) app.theme = i;
    }

    text("Players", .{}, 200, 355, 24, ink);
    for (2..max_players + 1) |n| {
        const x: f32 = @floatFromInt(200 + (n - 2) * 70);
        if (n == app.count) rl.drawRectangleRec(.init(x - 4, 386, 68, 44), rl.getColor(theme.accent));
        if (button(true, x, 390, 60, "{d}", .{n})) app.count = n;
    }
    for (0..app.count) |i| {
        const x: f32 = @floatFromInt(200 + (i % 3) * 300);
        const y: f32 = @floatFromInt(460 + (i / 3) * 60);
        token(i, .init(x + 14, y + 18), 14);
        if (button(true, x + 40, y, 220, "Player {d}: {s}", .{ i + 1, if (app.bots[i]) "Computer" else "Human" })) app.bots[i] = !app.bots[i];
    }

    if (button(true, 540, 650, 200, "Start game", .{}) or rl.isKeyPressed(.space)) {
        app.* = .{
            .theme = app.theme,
            .count = app.count,
            .bots = app.bots,
            .game = .init(theme, app.bots[0..app.count], seed),
        };
    }
}

fn play(app: *App, g: *Game) void {
    rl.clearBackground(rl.getColor(g.theme.background));
    app.timer += rl.getFrameTime();
    const walking = walkTokens(app, g);
    drawBoard(app, g);

    rl.drawRectangleRounded(.init(panel_x - 10, margin, panel_w + 20, board_size), 0.03, 8, rl.getColor(g.theme.board));
    drawPlayers(g);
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

fn token(player: usize, center: rl.Vector2, radius: f32) void {
    rl.drawCircleV(center, radius + 1.5, .white);
    rl.drawCircleV(center, radius, player_colors[player]);
    text("{d}", .{player + 1}, center.x - radius * 0.38, center.y - radius * 0.8, radius * 1.6, .white);
}

fn squareRect(sq: usize) rl.Rectangle {
    const far = margin + corner + 9 * tile;
    const i: f32 = @floatFromInt(sq % 10);
    const side = sq / 10;
    // Distance from the corner this side starts at.
    const along: f32 = if (sq % 10 == 0) 0 else corner + (i - 1) * tile;
    const len: f32 = if (sq % 10 == 0) corner else tile;
    return switch (side) {
        0 => .init(margin + board_size - along - len, far, len, corner),
        1 => .init(margin, margin + board_size - along - len, corner, len),
        2 => .init(margin + along, margin, len, corner),
        else => .init(far, margin + along, corner, len),
    };
}

fn drawBoard(app: *App, g: *Game) void {
    const theme = g.theme;
    rl.drawRectangle(margin, margin, board_size, board_size, rl.getColor(theme.board));

    for (squares, 0..) |s, i| {
        const sq: u8 = @intCast(i);
        const r = squareRect(sq);
        const lot = g.lots[sq];
        const hovered = rl.checkCollisionPointRec(rl.getMousePosition(), r);
        if (hovered) rl.drawRectangleRec(r, rl.fade(rl.getColor(theme.accent), 0.15));
        if (hovered and rl.isMouseButtonPressed(.left)) {
            if (app.trade) |*t| {
                if (g.tradable(sq, t.to)) t.lots[sq] = !t.lots[sq];
            } else app.selected = if (s.ownable()) sq else null;
        }

        var y = r.y + 4;
        if (s.kind == .street) {
            const bar: rl.Rectangle = .init(r.x, r.y, r.width, 14);
            rl.drawRectangleRec(bar, group_colors[s.group]);
            rl.drawRectangleLinesEx(bar, 1, ink);
            if (lot.houses == monopoly.hotel) {
                rl.drawRectangleRec(.init(r.x + r.width / 2 - 14, r.y + 2, 28, 10), .white);
                rl.drawRectangleRec(.init(r.x + r.width / 2 - 13, r.y + 3, 26, 8), .red);
            } else for (0..lot.houses) |h| {
                const x = r.x + 5 + @as(f32, @floatFromInt(h)) * 14;
                rl.drawRectangleRec(.init(x, r.y + 2, 10, 10), .white);
                rl.drawRectangleRec(.init(x + 1, r.y + 3, 8, 8), .dark_green);
            }
            y += 14;
        }
        textWrapped(g.squareName(sq), r.x + 3, y, r.width - 6, if (sq % 10 == 0) 18 else 13);
        if (lot.owner) |owner| {
            rl.drawRectangleRec(.init(r.x, r.y + r.height - 7, r.width, 7), player_colors[owner]);
            text("{d}{s}", .{ owner + 1, if (lot.mortgaged) " mortgaged" else "" }, r.x + 3, r.y + r.height - 19, 12, ink);
        } else if (s.price > 0) {
            var buf: [24]u8 = undefined;
            const price = std.fmt.bufPrint(&buf, "{s}{d}", .{ theme.currency, s.price }) catch unreachable;
            textCentered(price, r.x, r.y + r.height - 15, r.width, 12, ink);
        }
        rl.drawRectangleLinesEx(r, 1, ink);
        const picked = if (app.trade) |t| t.lots[sq] else app.selected == sq;
        if (picked) rl.drawRectangleLinesEx(r, 4, rl.getColor(theme.accent));
    }

    for (g.players[0..g.count], app.shown[0..g.count], 0..) |p, shown, i| {
        if (p.bankrupt) continue;
        const r = squareRect(shown);
        if (r.width > r.height) {
            // Side squares only have room for one row between the name and the price.
            token(i, .init(r.x + 11 + @as(f32, @floatFromInt(i)) * 16, r.y + 40), 7);
            continue;
        }
        const col: f32 = @floatFromInt(i % 3);
        const row: f32 = @floatFromInt(i / 3);
        token(i, .init(r.x + r.width / 2 + (col - 1) * 20, r.y + r.height / 2 + 2 + row * 20), 9);
    }

    const inner = margin + corner;
    const inner_w = 9 * tile;
    textCentered(theme.name, inner, inner + 30, inner_w, 56, rl.getColor(theme.accent));
    for (g.dice, 0..) |value, i| die(value, inner + inner_w / 2 - 75 + @as(f32, @floatFromInt(i)) * 85, inner + 120);
    for (g.log, 0..) |line, i| {
        const newest = i == g.log.len - 1;
        const y: f32 = @floatFromInt(inner + 235 + i * 26);
        textCentered(line.text(), inner, y, inner_w, @min(19, 19 * (inner_w - 20) / @max(1, textWidth(line.text(), 19))), if (newest) ink else rl.fade(ink, 0.6));
    }
}

fn die(value: u8, x: f32, y: f32) void {
    rl.drawRectangleRounded(.init(x, y, 65, 65), 0.25, 8, ink);
    rl.drawRectangleRounded(.init(x + 2, y + 2, 61, 61), 0.25, 8, .white);
    const pips = [6][]const u8{ &.{4}, &.{ 0, 8 }, &.{ 0, 4, 8 }, &.{ 0, 2, 6, 8 }, &.{ 0, 2, 4, 6, 8 }, &.{ 0, 2, 3, 5, 6, 8 } };
    for (pips[value - 1]) |p| {
        const col: f32 = @floatFromInt(p % 3);
        const row: f32 = @floatFromInt(p / 3);
        rl.drawCircleV(.init(x + 15 + col * 17.5, y + 15 + row * 17.5), 6, ink);
    }
}

fn drawPlayers(g: *const Game) void {
    for (g.players[0..g.count], 0..) |p, i| {
        const y: f32 = @floatFromInt(margin + 14 + i * 40);
        if (i == g.current) rl.drawRectangleRounded(.init(panel_x, y - 3, panel_w, 36), 0.3, 6, rl.fade(rl.getColor(g.theme.accent), 0.25));
        token(i, .init(panel_x + 20, y + 15), 12);
        text("Player {d}{s}", .{ i + 1, if (p.bot) " (computer)" else "" }, panel_x + 42, y + 4, 20, ink);
        if (p.bankrupt) {
            text("Bankrupt", .{}, panel_x + 230, y + 4, 20, ink);
        } else {
            text("{s}{d}", .{ g.theme.currency, p.cash }, panel_x + 230, y + 4, 20, if (p.cash < 0) .red else ink);
            if (p.jail_turn > 0) text("In jail", .{}, panel_x + 340, y + 6, 17, ink);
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
        text("Player {d} wins!", .{g.current + 1}, x, actions_y, 40, rl.getColor(g.theme.accent));
        return;
    }
    if (g.offer) |t| {
        const sq: u8 = @intCast(std.mem.indexOfScalar(bool, &t.lots, true).?);
        text("Player {d}, a trade offer for you", .{t.to + 1}, x, actions_y, 24, ink);
        text("Player {d} pays {s}{d} for {s}", .{ g.current + 1, cur, t.cash, g.squareName(sq) }, x, actions_y + 32, 20, ink);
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

    text("Player {d}'s turn", .{g.current + 1}, x, actions_y, 26, ink);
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
                    if (button(g.canPayFine(), x + half + 10, y, half, "Pay {s}{d} fine", .{ cur, monopoly.jail_fine })) g.payFine();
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

    rl.drawRectangleRec(.init(x, top, panel_w, 36), if (s.kind == .street) group_colors[s.group] else .light_gray);
    rl.drawRectangleRec(.init(x + 4, top + 4, panel_w - 8, 28), .white);
    text("{s}", .{g.squareName(sq)}, x + 12, top + 7, 22, ink);
    if (lot.owner) |o| {
        text("Player {d}{s}", .{ o + 1, if (lot.mortgaged) ", mortgaged" else "" }, x + half + 30, top + 9, 18, ink);
    } else text("Price {s}{d}", .{ cur, s.price }, x + half + 30, top + 9, 18, ink);

    switch (s.kind) {
        .street => {
            for (s.rent, 0..) |amount, i| {
                const y: f32 = @floatFromInt(top + 44 + i * 22);
                switch (i) {
                    0 => text("Rent (doubled with the full colour group)", .{}, x + 12, y, 17, ink),
                    1 => text("With 1 house", .{}, x + 12, y, 17, ink),
                    5 => text("With a hotel", .{}, x + 12, y, 17, ink),
                    else => text("With {d} houses", .{i}, x + 12, y, 17, ink),
                }
                text("{s}{d}", .{ cur, amount }, x + panel_w - 80, y, 17, ink);
            }
        },
        .station => text("Rent is {s}25, doubled for each further station owned.", .{cur}, x + 12, top + 46, 17, ink),
        else => text("Rent is 4x the dice, or 10x with both utilities.", .{}, x + 12, top + 46, 17, ink),
    }

    if (!can_act or lot.owner != g.current) return;
    if (s.kind == .street) {
        if (button(g.canBuild(sq), x, top + 184, half, "Build ({s}{d})", .{ cur, s.house_cost })) g.build(sq);
        if (button(g.canSell(sq), x + half + 10, top + 184, half, "Sell building ({s}{d})", .{ cur, @divExact(s.house_cost, 2) })) g.sell(sq);
    }
    if (lot.mortgaged) {
        if (button(g.canRedeem(sq), x, top + 228, half, "Pay off ({s}{d})", .{ cur, Game.redeemCost(sq) })) g.redeem(sq);
    } else if (button(g.canMortgage(sq), x, top + 228, half, "Mortgage ({s}{d})", .{ cur, @divExact(s.price, 2) })) g.mortgage(sq);
}

fn drawTrade(app: *App, g: *Game) void {
    const t = &app.trade.?;
    const cur = g.theme.currency;
    const x = panel_x;
    const half = (panel_w - 10) / 2;

    text("Trade", .{}, x, actions_y, 26, ink);
    if (button(true, x + half + 10, actions_y - 4, half, "With Player {d} (change)", .{t.to + 1})) {
        var to = (t.to + 1) % g.count;
        while (to == g.current or g.players[to].bankrupt) to = (to + 1) % g.count;
        t.* = .{ .to = to };
    }
    text("Click properties on the board to add or remove them.", .{}, x, actions_y + 40, 17, ink);

    var y: [2]f32 = .{ actions_y + 92, actions_y + 92 };
    text("Player {d} gives", .{g.current + 1}, x, actions_y + 66, 19, ink);
    text("Player {d} gives", .{t.to + 1}, x + half + 10, actions_y + 66, 19, ink);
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
        if (ok) text("Player {d} {s}.", .{ t.to + 1, if (accepts) "accepts this deal" else "wants a better deal" }, x, 654, 18, ink);
        if (button(accepts, x, 686, half, "Make trade", .{})) {
            g.trade(t.*);
            app.trade = null;
            return;
        }
    } else {
        text("Player {d} must agree before you press the button.", .{t.to + 1}, x, 654, 18, ink);
        if (button(ok, x, 686, half, "Both agree", .{})) {
            g.trade(t.*);
            app.trade = null;
            return;
        }
    }
    if (button(true, x + half + 10, 686, half, "Cancel", .{})) app.trade = null;
}
