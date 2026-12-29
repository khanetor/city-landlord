//! Text, buttons and colours shared by every screen.

const std = @import("std");
const rl = @import("raylib");
const rg = @import("raygui");
const monopoly = @import("monopoly");

pub const ink: rl.Color = .init(30, 30, 36, 255);
pub const group_colors = [8]rl.Color{
    .init(140, 84, 56, 255),  .init(150, 210, 240, 255),
    .init(214, 60, 146, 255), .init(242, 146, 32, 255),
    .init(222, 40, 40, 255),  .init(250, 220, 40, 255),
    .init(30, 160, 84, 255),  .init(24, 84, 170, 255),
};
pub const player_colors = [monopoly.max_players]rl.Color{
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
    // raygui's default grey text on grey buttons looks disabled.
    rg.setStyle(.default, .base_color_normal, @bitCast(@as(u32, 0xFFFFFFFF)));
    rg.setStyle(.default, .text_color_normal, @bitCast(@as(u32, 0x1E1E24FF)));
    rg.setStyle(.default, .text_color_focused, @bitCast(@as(u32, 0x1E1E24FF)));
    rg.setStyle(.default, .text_color_pressed, @bitCast(@as(u32, 0x1E1E24FF)));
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

pub fn button(enabled: bool, x: f32, y: f32, w: f32, comptime fmt: []const u8, args: anytype) bool {
    var buf: [96]u8 = undefined;
    const s = std.fmt.bufPrintSentinel(&buf, fmt, args, 0) catch return false;
    if (!enabled) rg.disable();
    defer rg.enable();
    return rg.button(.init(x, y, w, 36), s);
}
