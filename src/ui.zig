//! Text, buttons and colours shared by every screen.

const std = @import("std");
const rl = @import("raylib");
const rg = @import("raygui");
const rules = @import("rules");

pub const ink: rl.Color = .init(30, 30, 36, 255);
pub const outline: rl.Color = .init(36, 46, 71, 255);
pub const group_colors = [8]rl.Color{
    .init(140, 84, 56, 255),  .init(150, 210, 240, 255),
    .init(214, 60, 146, 255), .init(242, 146, 32, 255),
    .init(222, 40, 40, 255),  .init(250, 220, 40, 255),
    .init(30, 160, 84, 255),  .init(24, 84, 170, 255),
};
pub const player_colors = [rules.max_players]rl.Color{
    .init(196, 30, 58, 255),  .init(20, 90, 190, 255),
    .init(20, 130, 70, 255),  .init(190, 100, 0, 255),
    .init(120, 50, 160, 255), .init(60, 60, 60, 255),
};

var font: rl.Font = undefined;

/// The Latin letters are there for player names, including Vietnamese ones.
const codepoints = blk: {
    @setEvalBranchQuota(10_000);
    const ranges = [_][2]i32{ .{ ' ', '~' }, .{ 0xA0, 0x17F }, .{ 0x1A0, 0x1B0 }, .{ 0x1EA0, 0x1EF9 } };
    var list: []const i32 = &.{ '€', '₫', '฿', '₴' };
    for (ranges) |range| {
        var c = range[0];
        while (c <= range[1]) : (c += 1) list = list ++ .{c};
    }
    break :blk list[0..list.len].*;
};

pub fn init() !void {
    font = try rl.loadFontFromMemory(".ttf", @embedFile("assets/FiraSans-Medium.ttf"), 96, &codepoints);
    rl.genTextureMipmaps(&font.texture);
    rl.setTextureFilter(font.texture, .trilinear);
    rg.setFont(font);
    rg.setStyle(.default, .text_size, 18);
    rg.setStyle(.default, .text_spacing, 0);
    rg.setStyle(.textbox, .border_width, 0);
    rg.setStyle(.textbox, .text_padding, 10);
    rg.setStyle(.textbox, .base_color_pressed, 0);
    rg.setStyle(.default, .text_color_normal, @bitCast(@as(u32, 0x1E1E24FF)));
    rg.setStyle(.default, .text_color_focused, @bitCast(@as(u32, 0x1E1E24FF)));
    rg.setStyle(.default, .text_color_pressed, @bitCast(@as(u32, 0x1E1E24FF)));
    rg.setStyle(.listview, .list_items_height, list_row - 2);
    rg.setStyle(.listview, .list_items_spacing, 2);
    rg.setStyle(.listview, .list_items_border_width, 0);
    rg.setStyle(.listview, .border_width, 0);
    rg.setStyle(.listview, .text_alignment, 0);
    rg.setStyle(.listview, .text_padding, 8);
    rg.setStyle(.listview, .base_color_focused, @bitCast(@as(u32, 0xFFF4DFFF)));
    rg.setStyle(.listview, .base_color_pressed, @bitCast(@as(u32, 0x8CE7F6FF)));
}

pub fn deinit() void {
    rl.unloadFont(font);
}

pub fn text(comptime fmt: []const u8, args: anytype, x: f32, y: f32, size: f32, color: rl.Color) void {
    textRotated(fmt, args, x, y, size, 0, color);
}

pub fn textRotated(comptime fmt: []const u8, args: anytype, x: f32, y: f32, size: f32, degrees: f32, color: rl.Color) void {
    var buf: [192]u8 = undefined;
    const s = std.fmt.bufPrintSentinel(&buf, fmt, args, 0) catch return;
    rl.drawTextPro(font, s, .init(x, y), .init(0, 0), degrees, size, 0, color);
}

fn textWidth(s: []const u8, size: f32) f32 {
    var buf: [192]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{s}, 0) catch return 0;
    return rl.measureTextEx(font, z, size, 0).x;
}

fn fit(s: []const u8, w: f32, max_size: f32) f32 {
    return @min(max_size, max_size * w / @max(1, textWidth(s, max_size)));
}

/// Shrinks the text when it is wider than `w`.
pub fn textFit(s: []const u8, x: f32, y: f32, w: f32, max_size: f32, color: rl.Color) void {
    const size = fit(s, w, max_size);
    text("{s}", .{s}, x, y + (max_size - size) / 2, size, color);
}

pub fn textCentered(s: []const u8, x: f32, y: f32, w: f32, max_size: f32, color: rl.Color) void {
    const size = fit(s, w, max_size);
    text("{s}", .{s}, x + (w - textWidth(s, size)) / 2, y + (max_size - size) / 2, size, color);
}

/// Breaks lines at spaces and paints `plate` behind them, shrinking the text when a single word is too wide.
pub fn textWrapped(s: []const u8, x: f32, top: f32, w: f32, max_size: f32, plate: rl.Color) void {
    var size = max_size;
    var words = std.mem.tokenizeScalar(u8, s, ' ');
    while (words.next()) |word| size = @min(size, fit(word, w - 4, max_size));
    var y = top;
    var rest = s;
    while (rest.len > 0) {
        var end = rest.len;
        while (textWidth(rest[0..end], size) > w - 3.5) end = std.mem.lastIndexOfScalar(u8, rest[0..end], ' ') orelse break;
        rl.drawRectangleRec(.init(x, y, w, size + 1), plate);
        textCentered(rest[0..end], x, y, w, size, ink);
        y += size + 1;
        rest = std.mem.trimStart(u8, rest[end..], " ");
    }
}

fn buttonLabel(label: [:0]const u8, face: rl.Rectangle, color: rl.Color) void {
    var left = std.math.inf(f32);
    var right = -std.math.inf(f32);
    var pen: f32 = 0;
    var rest = label;
    while (rest.len != 0) {
        var bytes: i32 = 0;
        const cp = rl.getCodepointNext(rest, &bytes);
        rest = rest[@intCast(bytes)..];
        const glyph = rl.getGlyphInfo(font, cp);
        const rect = rl.getGlyphAtlasRec(font, cp);
        if (cp != ' ' and cp != '\t') {
            const x = pen + @as(f32, @floatFromInt(glyph.offsetX));
            left = @min(left, x);
            right = @max(right, x + rect.width);
        }
        pen += if (glyph.advanceX == 0) rect.width else @floatFromInt(glyph.advanceX);
    }
    if (right <= left) return;

    // Centered on the capitals, so letters like "g" and "p" do not push some labels up.
    const cap_middle = @as(f32, @floatFromInt(rl.getGlyphInfo(font, 'H').offsetY)) + rl.getGlyphAtlasRec(font, 'H').height / 2;
    const scale = @min(18 / @as(f32, @floatFromInt(font.baseSize)), (face.width - 10) / (right - left));
    rl.drawTextEx(font, label, .init(
        face.x + face.width / 2 - (left + right) * scale / 2,
        face.y + face.height / 2 - cap_middle * scale,
    ), scale * @as(f32, @floatFromInt(font.baseSize)), 0, color);
}

pub const ButtonTone = enum { neutral, selected, primary, danger };

pub fn button(enabled: bool, x: f32, y: f32, w: f32, comptime fmt: []const u8, args: anytype) bool {
    return styledButton(.neutral, enabled, x, y, w, fmt, args);
}

pub fn styledButton(tone: ButtonTone, enabled: bool, x: f32, y: f32, w: f32, comptime fmt: []const u8, args: anytype) bool {
    var buf: [96]u8 = undefined;
    const label = std.fmt.bufPrintSentinel(&buf, fmt, args, 0) catch return false;
    const bounds: rl.Rectangle = .init(x, y, w, 36);
    const hover = enabled and rl.checkCollisionPointRec(rl.getMousePosition(), bounds);
    const offset: f32 = if (hover and rl.isMouseButtonDown(.left)) 3 else 0;
    const colors: [2]u32 = if (!enabled) .{ 0xdbdee5ff, 0xaeb6c6ff } else switch (tone) {
        .neutral => .{ 0xfff4dfff, 0xcdb787ff },
        .selected => .{ 0x8ce7f6ff, 0x4199c3ff },
        .primary => .{ 0xffd45dff, 0xc9872dff },
        .danger => .{ 0xffb1a2ff, 0xd37470ff },
    };
    const edge = if (enabled) outline else rl.getColor(0x7a869fff);
    const face = rl.getColor(colors[0]);
    const light = if (hover) rl.colorLerp(face, .white, 0.25) else face;

    rl.drawRectangleRounded(bounds, 0.45, 8, edge);
    rl.drawRectangleRounded(.init(x + 2, y + 4, w - 4, 30), 0.43, 8, rl.getColor(colors[1]));
    const face_rect: rl.Rectangle = .init(x + 2, y + 2 + offset, w - 4, 29);
    rl.drawRectangleRounded(face_rect, 0.43, 8, light);
    if (enabled) rl.drawRectangleRounded(.init(x + 10, y + 4 + offset, w - 20, 3), 1, 6, rl.fade(.white, 0.45));
    buttonLabel(label, face_rect, if (enabled) ink else rl.getColor(0x4b5362ff));

    return hover and rl.isMouseButtonReleased(.left);
}

pub fn nameBox(bounds: rl.Rectangle, name: [:0]u8, editing: bool) bool {
    rl.drawRectangleRounded(bounds, 0.45, 8, if (editing) rl.getColor(0x2876a3ff) else outline);
    rl.drawRectangleRounded(.init(bounds.x + 2, bounds.y + 2, bounds.width - 4, bounds.height - 4), 0.45, 8, .ray_white);
    return rg.textBox(bounds, name, editing);
}

pub fn panel(bounds: rl.Rectangle) void {
    rl.drawRectangleRec(bounds, outline);
    rl.drawRectangleRec(.init(bounds.x + 2, bounds.y + 2, bounds.width - 4, bounds.height - 4), .ray_white);
}

pub const list_row = 32;

/// Returns the item that was clicked.
pub fn listBox(bounds: rl.Rectangle, items: [][*:0]u8, scroll: *i32, active: i32) ?usize {
    panel(bounds);
    var selected = active;
    var hovered: i32 = -1;
    _ = rg.listViewEx(.init(bounds.x + 2, bounds.y + 1, bounds.width - 4, bounds.height - 2), items, scroll, &selected, &hovered);
    return if (hovered >= 0 and rl.isMouseButtonPressed(.left)) @intCast(hovered) else null;
}
