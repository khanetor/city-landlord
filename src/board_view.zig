//! Draws the board: the squares, the playing pieces and the decorated middle.

const std = @import("std");
const rl = @import("raylib");
const rules = @import("rules");
const ui = @import("ui.zig");
const art = @import("art.zig");
const cityscape = @import("cityscape.zig");

const Game = rules.Game;
const squares = rules.board.squares;
const ink = ui.ink;

pub const margin = 10;
pub const size = 2 * corner + 9 * tile;
const corner = 102;
const tile = 64;
const bar_width = 14;
const plate: rl.Color = .init(255, 255, 255, 215);
const hotel_red: rl.Color = .init(210, 30, 40, 255);

pub const View = struct {
    pieces: [rules.max_players]art.Icon,
    /// Where each piece stands while it walks to its real square.
    shown: []const u8,
    picked: [40]bool,
    /// Seconds until the dice lie still.
    tumble: f32 = 0,
};

/// Returns the square under the mouse.
pub fn draw(g: *const Game, view: View) ?u8 {
    var hovered: ?u8 = null;
    for (0..40) |i| {
        const sq: u8 = @intCast(i);
        const r = squareRect(sq);
        drawSquare(g, sq, r);
        if (rl.checkCollisionPointRec(rl.getMousePosition(), r)) {
            hovered = sq;
            rl.drawRectangleRec(r, rl.fade(.white, 0.2));
        }
        rl.drawRectangleLinesEx(r, 1, ink);
    }
    drawMiddle(g, view.tumble);
    for (view.picked, 0..) |picked, sq| if (picked) {
        const r = squareRect(@intCast(sq));
        rl.drawRectangleLinesEx(.init(r.x - 4, r.y - 4, r.width + 8, r.height + 8), 5, rl.getColor(g.theme.accent));
        rl.drawRectangleLinesEx(.init(r.x - 1, r.y - 1, r.width + 2, r.height + 2), 2, .white);
    };
    for (0..40) |sq| drawTokens(g, view, @intCast(sq));
    return hovered;
}

fn squareRect(sq: u8) rl.Rectangle {
    const far = margin + corner + 9 * tile;
    const i: f32 = @floatFromInt(sq % 10);
    // Distance from the corner this side starts at.
    const along: f32 = if (sq % 10 == 0) 0 else corner + (i - 1) * tile;
    const len: f32 = if (sq % 10 == 0) corner else tile;
    return switch (sq / 10) {
        0 => .init(margin + size - along - len, far, len, corner),
        1 => .init(margin, margin + size - along - len, corner, len),
        2 => .init(margin + along, margin, len, corner),
        else => .init(far, margin + along, corner, len),
    };
}

/// The colour bar faces the middle of the board, as on a printed one.
fn barRect(sq: u8, r: rl.Rectangle) rl.Rectangle {
    return switch (sq / 10) {
        0 => .init(r.x, r.y, r.width, bar_width),
        1 => .init(r.x + r.width - bar_width, r.y, bar_width, r.height),
        2 => .init(r.x, r.y + r.height - bar_width, r.width, bar_width),
        else => .init(r.x, r.y, bar_width, r.height),
    };
}

/// The part of a square that is not colour bar.
fn contentRect(sq: u8, r: rl.Rectangle) rl.Rectangle {
    if (squares[sq].kind != .street) return r;
    return switch (sq / 10) {
        0 => .init(r.x, r.y + bar_width, r.width, r.height - bar_width),
        1 => .init(r.x, r.y, r.width - bar_width, r.height),
        2 => .init(r.x, r.y, r.width, r.height - bar_width),
        else => .init(r.x + bar_width, r.y, r.width - bar_width, r.height),
    };
}

fn drawSquare(g: *const Game, sq: u8, r: rl.Rectangle) void {
    const s = squares[sq];
    rl.drawRectangleRec(r, rl.getColor(g.theme.board));
    switch (s.kind) {
        .start => {
            var buf: [24]u8 = undefined;
            const bonus = std.fmt.bufPrint(&buf, "+{s}{d}", .{ g.theme.currency, rules.salary }) catch unreachable;
            return drawCorner(g, r, "START", .key, bonus);
        },
        .jail => return drawJail(g, r),
        .park => return drawCorner(g, r, "CITY", .tree, "PARK"),
        .go_to_jail => return drawCorner(g, r, "GO TO", .siren, "JAIL"),
        else => {},
    }

    const c = contentRect(sq, r);
    const center: rl.Vector2 = .init(c.x + c.width / 2, c.y + c.height / 2);
    const icon_size: f32 = if (c.width > c.height) 34 else 42;
    switch (s.kind) {
        .street => {
            cityscape.draw(g.theme, s.index, .init(c.x + 2, c.y + 24, c.width - 4, c.height - 39));
            drawBar(barRect(sq, r), s.group, g.lots[sq].houses);
        },
        .station => art.icon(stationIcon(g.squareName(sq)), center, icon_size),
        .utility => art.icon(if (s.index == 0) .bulb else .tap, center, icon_size),
        .tax => art.icon(if (sq == 4) .money_bag else .ring, center, icon_size),
        .fund => art.icon(.city_hall, center, icon_size),
        .surprise => art.icon(.gift, center, icon_size),
        .start, .jail, .park, .go_to_jail => unreachable,
    }
    if (s.kind != .street and c.width > c.height) {
        // A second line would run into the icon.
        ui.textCentered(g.squareName(sq), c.x + 3, c.y + 2, c.width - 6, 13, ink);
    } else ui.textWrapped(g.squareName(sq), c.x, c.y + 1, c.width, 13, if (s.kind == .street) plate else .blank);

    const strip: rl.Rectangle = .init(c.x, c.y + c.height - 15, c.width, 15);
    if (g.lots[sq].owner) |owner| {
        if (g.lots[sq].mortgaged) {
            rl.drawRectangleRec(c, .init(0, 0, 0, 150));
            ui.textCentered("MORTGAGED", c.x + 3, center.y - 7, c.width - 6, 14, .white);
        }
        rl.drawRectangleRec(strip, ui.player_colors[owner]);
        ui.textCentered(g.players[owner].name, strip.x + 3, strip.y + 1, strip.width - 6, 13, .white);
    } else if (s.price > 0) {
        var buf: [24]u8 = undefined;
        const price = std.fmt.bufPrint(&buf, "{s}{d}", .{ g.theme.currency, s.price }) catch unreachable;
        if (s.kind == .street) rl.drawRectangleRec(strip, plate);
        ui.textCentered(price, strip.x, strip.y + 1, strip.width, 13, ink);
    }
}

fn drawBar(bar: rl.Rectangle, group: u8, houses: u8) void {
    rl.drawRectangleRec(bar, ui.group_colors[group]);
    rl.drawRectangleLinesEx(bar, 1, ink);
    const upright = bar.height > bar.width;
    if (houses == rules.hotel) {
        const r: rl.Rectangle = if (upright)
            .init(bar.x + 2, bar.y + bar.height / 2 - 14, 10, 28)
        else
            .init(bar.x + bar.width / 2 - 14, bar.y + 2, 28, 10);
        rl.drawRectangleRec(r, hotel_red);
        rl.drawRectangleLinesEx(r, 1, .white);
    } else for (0..houses) |h| {
        const along = 5 + @as(f32, @floatFromInt(h)) * 14;
        const r: rl.Rectangle = if (upright) .init(bar.x + 2, bar.y + along, 10, 10) else .init(bar.x + along, bar.y + 2, 10, 10);
        rl.drawRectangleRec(r, .dark_green);
        rl.drawRectangleLinesEx(r, 1, .white);
    }
}

fn stationIcon(name: []const u8) art.Icon {
    const kinds = [_]struct { []const u8, art.Icon }{
        .{ "Airport", .plane }, .{ "Metro", .metro },   .{ "Terminal", .bus },
        .{ "Dock", .ferry },    .{ "Harbour", .ferry }, .{ "Wharf", .ferry },
        .{ "Ferry", .ferry },   .{ "Subway", .metro },
    };
    for (kinds) |kind| if (std.mem.endsWith(u8, name, kind[0])) return kind[1];
    return .train;
}

/// Corners carry the country's colours and pattern, like the middle of the board.
fn drawCornerBase(g: *const Game, r: rl.Rectangle) void {
    rl.drawRectangleRec(r, rl.getColor(g.theme.style.field));
    art.wallpaper(r, 34, rl.fade(rl.getColor(g.theme.style.ornament), 0.15));
}

fn drawCorner(g: *const Game, r: rl.Rectangle, above: []const u8, which: art.Icon, below: []const u8) void {
    const ornament = rl.getColor(g.theme.style.ornament);
    const center: rl.Vector2 = .init(r.x + r.width / 2, r.y + r.height / 2);
    drawCornerBase(g, r);
    rl.drawCircleV(center, 29, ornament);
    rl.drawCircleV(center, 27, rl.getColor(g.theme.board));
    art.icon(which, center, 38);
    ui.textCentered(above, r.x + 4, r.y + 3, r.width - 8, 18, ornament);
    ui.textCentered(below, r.x + 4, r.y + r.height - 21, r.width - 8, 18, ornament);
}

/// Prisoners sit in the cell; visitors stand on the strip around it.
const cell_offset = 30;

fn drawJail(g: *const Game, r: rl.Rectangle) void {
    const ornament = rl.getColor(g.theme.style.ornament);
    const cell: rl.Rectangle = .init(r.x + cell_offset, r.y, r.width - cell_offset, r.height - cell_offset);
    drawCornerBase(g, r);
    rl.drawRectangleRec(cell, rl.getColor(g.theme.board));
    rl.drawRectangleLinesEx(cell, 3, ornament);
    art.icon(.lock, .init(cell.x + cell.width / 2, cell.y + 31), 42);
    ui.textCentered("IN JAIL", cell.x, cell.y + 54, cell.width, 14, ink);
    ui.textCentered("VISITORS", r.x + 4, r.y + r.height - 24, r.width - 8, 18, ornament);
}

fn drawTokens(g: *const Game, view: View, sq: u8) void {
    const r = squareRect(sq);
    if (sq == rules.board.jail) {
        drawTokenGroup(g, view, sq, true, .init(r.x + cell_offset, r.y + 4, r.width - cell_offset, 54));
        drawTokenGroup(g, view, sq, false, .init(r.x, r.y + r.height - cell_offset, r.width, cell_offset));
    } else if (sq % 10 == 0) {
        drawTokenGroup(g, view, sq, false, .init(r.x + 8, r.y + 22, r.width - 16, 58));
    } else {
        const c = contentRect(sq, r);
        // Names take two lines on the narrow squares.
        const top: f32 = if (c.width > c.height) 14 else 28;
        drawTokenGroup(g, view, sq, false, .init(c.x, c.y + top, c.width, c.height - top - 15));
    }
}

/// Lays out everyone standing in one area as large as the space allows.
fn drawTokenGroup(g: *const Game, view: View, sq: u8, jailed: bool, area: rl.Rectangle) void {
    var here: [rules.max_players]usize = undefined;
    var n: usize = 0;
    for (g.players[0..g.count], view.shown[0..g.count], 0..) |p, shown, i| {
        if (p.bankrupt or shown != sq or (p.jail_turn > 0 and p.pos == sq) != jailed) continue;
        here[n] = i;
        n += 1;
    }
    var columns: usize = 1;
    var cell: f32 = 0;
    for (1..n + 1) |c| {
        const rows = std.math.divCeil(usize, n, c) catch unreachable;
        const fits = @min(area.width / @as(f32, @floatFromInt(c)), area.height / @as(f32, @floatFromInt(rows)));
        if (fits > cell) {
            cell = fits;
            columns = c;
        }
    }
    cell = @min(cell, 40);
    for (here[0..n], 0..) |player, i| {
        const row = i / columns;
        const in_row = @min(columns, n - row * columns);
        const rows = std.math.divCeil(usize, n, columns) catch unreachable;
        const dx = @as(f32, @floatFromInt(i % columns)) - @as(f32, @floatFromInt(in_row - 1)) / 2;
        const dy = @as(f32, @floatFromInt(row)) - @as(f32, @floatFromInt(rows - 1)) / 2;
        const center: rl.Vector2 = .init(area.x + area.width / 2 + dx * cell, area.y + area.height / 2 + dy * cell);
        art.token(player, view.pieces[player], center, cell / 2 - 1.5);
    }
}

fn drawMiddle(g: *const Game, tumble: f32) void {
    const style = g.theme.style;
    const ornament = rl.getColor(style.ornament);
    const x = margin + corner;
    const y = margin + corner;
    const w = 9 * tile;
    const frame = 24;

    rl.drawRectangle(x, y, w, w, rl.getColor(style.field));
    art.wallpaper(.init(x, y, w, w), 48, rl.fade(ornament, 0.12));
    art.wallpaper(.init(x, y, w, frame), frame, ornament);
    art.wallpaper(.init(x, y + w - frame, w, frame), frame, ornament);
    art.wallpaper(.init(x, y + frame, frame, w - 2 * frame), frame, ornament);
    art.wallpaper(.init(x + w - frame, y + frame, frame, w - 2 * frame), frame, ornament);
    rl.drawRectangleLinesEx(.init(x, y, w, w), 2, ornament);
    rl.drawRectangleLinesEx(.init(x + frame, y + frame, w - 2 * frame, w - 2 * frame), 2, ornament);

    ui.textCentered(g.theme.name, x + 40, y + 34, w - 80, 54, ornament);
    drawDeck(x + 54, y + 108, .init(196, 170, 232, 255), .gift, "SURPRISE");
    drawDeck(x + w - 54 - 120, y + 108, .init(150, 214, 190, 255), .city_hall, "CITY FUND");
    for (g.dice, 0..) |value, i| drawDie(value, i, tumble);
    for (style.icons, 0..) |which, i| art.icon(which, .init(x + 105 + @as(f32, @floatFromInt(i)) * 122, y + 262), 64);

    const log = g.log[g.log.len - 9 ..];
    rl.drawRectangleRounded(.init(x + 40, y + 298, w - 80, 240), 0.06, 8, rl.getColor(g.theme.board));
    ui.text("Turn activity", .{}, x + 54, y + 309, 18, ink);
    const cur = g.theme.currency;
    const delta = g.turnCashChange();
    var summary: [96]u8 = undefined;
    const balance = std.fmt.bufPrint(&summary, "This turn: {s}{d} to {s}{d} ({s}{s}{d})", .{
        cur, g.turn_opening_cash, cur, g.players[g.current].cash, cashSign(delta), cur, @abs(delta),
    }) catch unreachable;
    ui.textCentered(balance, x + 195, y + 309, w - 247, 17, cashColor(delta));
    rl.drawLine(x + 54, y + 332, x + w - 54, y + 332, rl.fade(ink, 0.22));

    if (log[log.len - 1].len == 0) ui.text("No activity yet.", .{}, x + 54, y + 339, 17, rl.fade(ink, 0.7));
    var top: f32 = y + 339;
    for (log) |line| {
        if (line.len == 0) continue;
        defer top += 21;
        const change = line.cash_change;
        const width: f32 = if (change == 0) w - 108 else w - 225;
        ui.textFit(line.text(), x + 54, top, width, 17, if (change != 0) ink else rl.fade(ink, 0.7));
        if (change != 0) {
            const color = cashColor(change);
            rl.drawRectangleRounded(.init(x + w - 159, top - 1, 105, 20), 0.5, 6, rl.fade(color, 0.13));
            var amount: [32]u8 = undefined;
            const label = std.fmt.bufPrint(&amount, "{s}{s}{d}", .{ cashSign(change), cur, @abs(change) }) catch unreachable;
            ui.textCentered(label, x + w - 155, top, 97, 16, color);
        }
    }
}

fn cashSign(amount: i32) []const u8 {
    return if (amount < 0) "-" else if (amount > 0) "+" else "";
}

fn cashColor(amount: i32) rl.Color {
    return if (amount < 0) rl.getColor(0x9d2637ff) else if (amount > 0) rl.getColor(0x17634bff) else ink;
}

fn drawDeck(x: f32, y: f32, color: rl.Color, which: art.Icon, name: []const u8) void {
    for (0..3) |i| {
        const shift = 6 - @as(f32, @floatFromInt(i)) * 3;
        rl.drawRectangleRounded(.init(x + shift, y + shift, 120, 76), 0.12, 6, ink);
        rl.drawRectangleRounded(.init(x + shift + 1, y + shift + 1, 118, 74), 0.12, 6, color);
    }
    art.icon(which, .init(x + 60, y + 30), 48);
    ui.textCentered(name, x + 6, y + 57, 108, 14, ink);
}

/// Where the button to roll goes, right under the dice.
pub const roll_button: rl.Vector2 = .init(margin + size / 2 - roll_button_width / 2, margin + corner + 188);
pub const roll_button_width = 190;

/// Spins and shows other values while it tumbles, slower and slower until it lies still.
fn drawDie(result: u8, i: usize, tumble: f32) void {
    const side: f32 = if (i == 0) -1 else 1;
    const slowing = tumble * tumble;
    const turns: usize = @floor(slowing * 7);
    const value = (result - 1 + turns * (1 + 4 * i)) % 6 + 1;
    rl.gl.rlPushMatrix();
    defer rl.gl.rlPopMatrix();
    rl.gl.rlTranslatef(margin + size / 2 + side * 37.5, margin + corner + 144, 0);
    rl.gl.rlRotatef(side * slowing * 260, 0, 0, 1);
    const x = -32.5;
    const y = -32.5;
    rl.drawRectangleRounded(.init(x, y, 65, 65), 0.25, 8, ink);
    rl.drawRectangleRounded(.init(x + 1, y + 1, 63, 63), 0.25, 8, .white);
    const pips = [6][]const u8{ &.{4}, &.{ 0, 8 }, &.{ 0, 4, 8 }, &.{ 0, 2, 6, 8 }, &.{ 0, 2, 4, 6, 8 }, &.{ 0, 2, 3, 5, 6, 8 } };
    for (pips[value - 1]) |p| {
        const col: f32 = @floatFromInt(p % 3);
        const row: f32 = @floatFromInt(p / 3);
        rl.drawCircleV(.init(x + 15 + col * 17.5, y + 15 + row * 17.5), 6, ink);
    }
}
