//! Draws the board: the squares, the playing pieces and the decorated middle.

const std = @import("std");
const rl = @import("raylib");
const monopoly = @import("monopoly");
const ui = @import("ui.zig");
const art = @import("art.zig");

const Game = monopoly.Game;
const squares = monopoly.board.squares;
const ink = ui.ink;

pub const margin = 10;
pub const size = 2 * corner + 9 * tile;
const corner = 102;
const tile = 64;
const bar_width = 14;
const plate: rl.Color = .init(255, 255, 255, 215);
const jail_orange: rl.Color = .init(240, 138, 36, 255);
const signal_red: rl.Color = .init(210, 30, 40, 255);

pub const View = struct {
    avatars: []const art.Icon,
    /// Where each piece stands while it walks to its real square.
    shown: []const u8,
    picked: [40]bool,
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
    drawMiddle(g);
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
        .go => return drawGo(g, r),
        .jail => return drawJail(r),
        .parking => return drawCorner(r, "FREE", .car, "PARKING"),
        .go_to_jail => return drawCorner(r, "GO TO", .police, "JAIL"),
        else => {},
    }

    const c = contentRect(sq, r);
    const center: rl.Vector2 = .init(c.x + c.width / 2, c.y + c.height / 2);
    const icon_size: f32 = if (c.width > c.height) 34 else 42;
    switch (s.kind) {
        .street => {
            art.photo(s.index, c);
            drawBar(barRect(sq, r), s.group, g.lots[sq].houses);
        },
        .station => art.icon(stationIcon(g.squareName(sq)), center, icon_size),
        .utility => art.icon(if (s.index == 0) .bulb else .tap, center, icon_size),
        .tax => art.icon(if (sq == 4) .money_bag else .ring, center, icon_size),
        .chest => art.icon(.chest, .init(center.x, center.y + 8), 44),
        .chance => {
            const color = switch (sq) {
                7 => signal_red,
                22 => ui.group_colors[7],
                else => jail_orange,
            };
            ui.textCentered("?", c.x, c.y + c.height / 2 - 16, c.width, 48, color);
        },
        .go, .jail, .parking, .go_to_jail => unreachable,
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
    if (houses == monopoly.hotel) {
        const r: rl.Rectangle = if (upright)
            .init(bar.x + 2, bar.y + bar.height / 2 - 14, 10, 28)
        else
            .init(bar.x + bar.width / 2 - 14, bar.y + 2, 28, 10);
        rl.drawRectangleRec(r, signal_red);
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
    };
    for (kinds) |kind| if (std.mem.endsWith(u8, name, kind[0])) return kind[1];
    return .train;
}

fn drawCorner(r: rl.Rectangle, above: []const u8, which: art.Icon, below: []const u8) void {
    ui.textCentered(above, r.x, r.y + 5, r.width, 19, ink);
    art.icon(which, .init(r.x + r.width / 2, r.y + r.height / 2), 58);
    ui.textCentered(below, r.x, r.y + r.height - 23, r.width, 19, ink);
}

fn drawGo(g: *const Game, r: rl.Rectangle) void {
    var buf: [32]u8 = undefined;
    const collect = std.fmt.bufPrint(&buf, "COLLECT {s}{d}", .{ g.theme.currency, monopoly.go_salary }) catch unreachable;
    ui.textCentered(collect, r.x + 4, r.y + 5, r.width - 8, 12, ink);
    ui.textCentered("AS YOU PASS", r.x + 4, r.y + 18, r.width - 8, 12, ink);
    ui.textCentered("GO", r.x, r.y + 26, r.width, 52, signal_red);
    const y = r.y + 86;
    rl.drawTriangle(.init(r.x + 8, y), .init(r.x + 32, y + 12), .init(r.x + 32, y - 12), signal_red);
    rl.drawRectangleRec(.init(r.x + 31, y - 5, 62, 10), signal_red);
}

/// Prisoners sit in the cell; visitors stand on the strip around it.
const cell_offset = 30;

fn drawJail(r: rl.Rectangle) void {
    const cell: rl.Rectangle = .init(r.x + cell_offset, r.y, r.width - cell_offset, r.height - cell_offset);
    rl.drawRectangleRec(cell, jail_orange);
    art.icon(.prisoner, .init(cell.x + cell.width / 2, cell.y + 32), 46);
    for (0..5) |i| {
        const x = cell.x + 8 + @as(f32, @floatFromInt(i)) * 13;
        rl.drawRectangleRec(.init(x, cell.y + 4, 4, 54), .init(50, 50, 58, 255));
    }
    rl.drawRectangleRec(.init(cell.x + 4, cell.y + 3, cell.width - 8, 4), .init(50, 50, 58, 255));
    rl.drawRectangleRec(.init(cell.x + 4, cell.y + 55, cell.width - 8, 4), .init(50, 50, 58, 255));
    ui.textCentered("IN JAIL", cell.x, cell.y + 58, cell.width, 14, ink);
    rl.drawRectangleLinesEx(cell, 1, ink);
    ui.textRotated("JUST", .{}, r.x + 7, r.y + 58, 17, -90, ink);
    ui.textCentered("VISITING", r.x + 10, r.y + r.height - 23, r.width - 10, 17, ink);
}

fn drawTokens(g: *const Game, view: View, sq: u8) void {
    const r = squareRect(sq);
    if (sq == monopoly.board.jail) {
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
    var here: [monopoly.max_players]usize = undefined;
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
        art.token(player, view.avatars[player], center, cell / 2 - 1.5);
    }
}

fn drawMiddle(g: *const Game) void {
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
    drawDeck(x + 54, y + 108, jail_orange, "CHANCE");
    drawDeck(x + w - 54 - 120, y + 108, .init(120, 190, 230, 255), "COMMUNITY CHEST");
    ui.textCentered("?", x + 54, y + 107, 120, 52, .white);
    art.icon(.chest, .init(x + w - 54 - 60, y + 136), 50);
    for (g.dice, 0..) |value, i| drawDie(value, x + w / 2 - 70 + @as(f32, @floatFromInt(i)) * 75, y + 112);
    for (style.icons, 0..) |which, i| art.icon(which, .init(x + 105 + @as(f32, @floatFromInt(i)) * 122, y + 240), 92);

    const log = g.log[g.log.len - 9 ..];
    rl.drawRectangleRounded(.init(x + 40, y + 298, w - 80, 240), 0.06, 8, rl.fade(rl.getColor(g.theme.board), 0.95));
    for (log, 0..) |line, i| {
        const top: f32 = @floatFromInt(y + 306 + i * 25);
        ui.textCentered(line.text(), x + 50, top, w - 100, 19, if (i == log.len - 1) ink else rl.fade(ink, 0.65));
    }
}

fn drawDeck(x: f32, y: f32, color: rl.Color, name: []const u8) void {
    for (0..3) |i| {
        const shift = 6 - @as(f32, @floatFromInt(i)) * 3;
        rl.drawRectangleRounded(.init(x + shift, y + shift, 120, 76), 0.12, 6, ink);
        rl.drawRectangleRounded(.init(x + shift + 1, y + shift + 1, 118, 74), 0.12, 6, color);
    }
    ui.textCentered(name, x + 6, y + 57, 108, 14, ink);
}

fn drawDie(value: u8, x: f32, y: f32) void {
    rl.drawRectangleRounded(.init(x, y, 65, 65), 0.25, 8, ink);
    rl.drawRectangleRounded(.init(x + 1, y + 1, 63, 63), 0.25, 8, .white);
    const pips = [6][]const u8{ &.{4}, &.{ 0, 8 }, &.{ 0, 4, 8 }, &.{ 0, 2, 6, 8 }, &.{ 0, 2, 4, 6, 8 }, &.{ 0, 2, 3, 5, 6, 8 } };
    for (pips[value - 1]) |p| {
        const col: f32 = @floatFromInt(p % 3);
        const row: f32 = @floatFromInt(p / 3);
        rl.drawCircleV(.init(x + 15 + col * 17.5, y + 15 + row * 17.5), 6, ink);
    }
}
