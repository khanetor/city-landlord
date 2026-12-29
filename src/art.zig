//! Icons, country patterns and street photos.

const std = @import("std");
const rl = @import("raylib");
const monopoly = @import("monopoly");
const ui = @import("ui.zig");
const icon_list = monopoly.icons;

pub const Icon = icon_list.Icon;
pub const avatar_count = icon_list.avatar_count;

const icon_cell = 128;
const pattern_cell = 64;
const photo_w = 320;
const photo_h = 240;
const photo_columns = 5;

var icons: rl.Texture2D = undefined;
var patterns: rl.Image = undefined;
var themed: ?struct { theme: *const monopoly.Theme, pattern: rl.Texture2D, photos: rl.Texture2D } = null;

pub fn init() !void {
    const sheet = try rl.loadImageFromMemory(".png", @embedFile("assets/icons.png"));
    defer rl.unloadImage(sheet);
    icons = try smoothTexture(sheet);
    patterns = try rl.loadImageFromMemory(".png", @embedFile("assets/patterns.png"));
}

pub fn deinit() void {
    unloadTheme();
    rl.unloadImage(patterns);
    rl.unloadTexture(icons);
}

fn smoothTexture(image: rl.Image) !rl.Texture2D {
    var texture = try rl.loadTextureFromImage(image);
    rl.genTextureMipmaps(&texture);
    rl.setTextureFilter(texture, .trilinear);
    return texture;
}

fn unloadTheme() void {
    if (themed) |t| {
        rl.unloadTexture(t.pattern);
        rl.unloadTexture(t.photos);
    }
    themed = null;
}

/// `wallpaper` and `photo` draw the most recently used theme.
pub fn useTheme(theme: *const monopoly.Theme) !void {
    if (themed) |t| if (t.theme == theme) return;
    const x: f32 = @floatFromInt(@as(u32, theme.style.pattern) * pattern_cell);
    const cropped = rl.imageFromImage(patterns, .init(x, 0, pattern_cell, pattern_cell));
    defer rl.unloadImage(cropped);
    const sheet = try rl.loadImageFromMemory(".jpg", theme.photos);
    defer rl.unloadImage(sheet);

    const pattern = try smoothTexture(cropped);
    errdefer rl.unloadTexture(pattern);
    const photos = try smoothTexture(sheet);
    unloadTheme();
    themed = .{ .theme = theme, .pattern = pattern, .photos = photos };
}

pub fn icon(which: Icon, center: rl.Vector2, size: f32) void {
    const i: u32 = @backingInt(which);
    const source: rl.Rectangle = .init(
        @floatFromInt(i % icon_list.columns * icon_cell),
        @floatFromInt(i / icon_list.columns * icon_cell),
        icon_cell,
        icon_cell,
    );
    rl.drawTexturePro(icons, source, .init(center.x - size / 2, center.y - size / 2, size, size), .init(0, 0), 0, .white);
}

/// Repeats the country's pattern over `r`, relying on textures wrapping around.
pub fn wallpaper(r: rl.Rectangle, tile_size: f32, color: rl.Color) void {
    const scale = pattern_cell / tile_size;
    rl.drawTexturePro(themed.?.pattern, .init(0, 0, r.width * scale, r.height * scale), r, .init(0, 0), 0, color);
}

/// Fills `r` with the middle of a street's photo.
pub fn photo(street: u8, r: rl.Rectangle) void {
    const scale = @min(photo_w / r.width, photo_h / r.height);
    // One pixel is trimmed so neighbours on the sheet do not bleed in.
    const w = r.width * scale - 2;
    const h = r.height * scale - 2;
    const left: f32 = @floatFromInt(@as(u32, street % photo_columns) * photo_w);
    const top: f32 = @floatFromInt(@as(u32, street / photo_columns) * photo_h);
    const source: rl.Rectangle = .init(left + (photo_w - w) / 2, top + (photo_h - h) / 2, w, h);
    rl.drawTexturePro(themed.?.photos, source, r, .init(0, 0), 0, .white);
}

/// A pewter playing piece on a disc in the player's colour.
pub fn token(player: usize, avatar: Icon, center: rl.Vector2, radius: f32) void {
    rl.drawCircleV(center, radius + 1, .white);
    rl.drawCircleV(center, radius, ui.player_colors[player]);
    rl.drawCircleV(center, radius * 0.84, .init(240, 242, 246, 255));
    icon(avatar, center, radius * 1.4);
}
