const std = @import("std");
const rl = @import("raylib");
const Theme = @import("rules").Theme;
const Pattern = @import("rules").Pattern;

const V = rl.Vector2;
const Color = rl.Color;
const Roof = enum { gable, terrace, tiered, spire };

const Palette = struct {
    wall: u32,
    roof: u32,
    lawn: u32,
    shape: Roof,
};

fn palette(pattern: Pattern) Palette {
    return switch (pattern) {
        .vietnam => .{ .wall = 0xffd49e, .roof = 0xc9543b, .lawn = 0x86bd73, .shape = .terrace },
        .finland => .{ .wall = 0xe8d5a8, .roof = 0x426e8a, .lawn = 0xa9bc98, .shape = .gable },
        .usa => .{ .wall = 0x98c1d5, .roof = 0x336e8d, .lawn = 0x82b1a1, .shape = .terrace },
        .canada => .{ .wall = 0xe7c9a8, .roof = 0x795759, .lawn = 0x83ad91, .shape = .gable },
        .taiwan => .{ .wall = 0xf3d9a4, .roof = 0xb95546, .lawn = 0x8bbe95, .shape = .tiered },
        .china => .{ .wall = 0xffe0ad, .roof = 0xb3403b, .lawn = 0x91b96b, .shape = .tiered },
        .japan => .{ .wall = 0xf5e1d4, .roof = 0x475878, .lawn = 0xa8c89a, .shape = .tiered },
        .thailand => .{ .wall = 0xffdc92, .roof = 0xbd523d, .lawn = 0x90c48c, .shape = .spire },
        .sweden => .{ .wall = 0xe2a06c, .roof = 0x894e51, .lawn = 0x9dbf84, .shape = .gable },
        .germany => .{ .wall = 0xf7e0bc, .roof = 0xaa5550, .lawn = 0xaac184, .shape = .gable },
        .france => .{ .wall = 0xf1d0a5, .roof = 0x686d85, .lawn = 0xb4c895, .shape = .spire },
        .switzerland => .{ .wall = 0xdba374, .roof = 0x865b49, .lawn = 0x8dbd8b, .shape = .gable },
        .czechia => .{ .wall = 0xf4ceab, .roof = 0xc46848, .lawn = 0xa6bb84, .shape = .spire },
        .ukraine => .{ .wall = 0xfbe6ad, .roof = 0x517cb2, .lawn = 0x94be80, .shape = .gable },
    };
}

const Lot = struct {
    width: f32,
    depth: f32,
    floors: u8,
    height: f32,
    tint: f32,
    annex: bool,
};

fn lotFor(street: u8, city: []const u8) Lot {
    var seed: u32 = street;
    for (city) |ch| seed = (seed ^ ch) *% 16777619;
    const floors = 1 + street / 8 + @as(u8, @intFromBool(seed & 16 != 0));
    return .{
        .width = 21 + f(seed % 9),
        .depth = 19 + f(seed >> 8 & 7),
        .floors = floors,
        .height = 7 * f(floors) + 3,
        .tint = 0.88 + 0.04 * f(seed >> 16 & 3),
        .annex = seed & 4 != 0,
    };
}

fn f(n: anytype) f32 {
    return @floatFromInt(n);
}

fn color(rgb: u32, shade: f32) Color {
    return .init(@intFromFloat(f(rgb >> 16) * shade), @intFromFloat(f(rgb >> 8 & 255) * shade), @intFromFloat(f(rgb & 255) * shade), 255);
}

const Canvas = struct {
    origin: V,
    scale: f32,

    fn point(c: Canvas, x: f32, y: f32, z: f32) V {
        return .init(c.origin.x + (x - y) * c.scale, c.origin.y + ((x + y) * 0.48 - z) * c.scale);
    }

    fn slab(c: Canvas, x: f32, y: f32, w: f32, d: f32, z: f32, top: f32, rgb: u32, shade: f32) void {
        const a = c.point(x, y, top);
        const b = c.point(x + w, y, top);
        const front = c.point(x + w, y + d, top);
        const side = c.point(x, y + d, top);
        const low = c.point(x + w, y + d, z);
        quad(side, front, low, c.point(x, y + d, z), color(rgb, shade * 0.88));
        quad(b, front, low, c.point(x + w, y, z), color(rgb, shade * 0.70));
        quad(a, b, front, side, color(rgb, shade));
    }

    fn tree(c: Canvas, x: f32, y: f32, leaf: u32) void {
        const p = c.point(x, y, 0);
        const crown = c.point(x, y, 9);
        rl.drawEllipseV(p, 5 * c.scale, 2 * c.scale, rl.fade(.black, 0.2));
        rl.drawLineEx(p, crown, 2 * c.scale, color(0x765642, 1));
        rl.drawCircleV(crown, 5 * c.scale, color(leaf, 0.67));
        rl.drawCircleV(c.point(x - 1, y, 11), 3.6 * c.scale, color(leaf, 0.86));
    }
};

fn tri(a: V, b: V, c: V, paint: Color) void {
    const cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if (cross < 0) rl.drawTriangle(a, b, c, paint) else rl.drawTriangle(a, c, b, paint);
}

fn quad(a: V, b: V, c: V, d: V, paint: Color) void {
    tri(a, b, c, paint);
    tri(a, c, d, paint);
}

fn roof(c: Canvas, w: f32, d: f32, h: f32, p: Palette) void {
    const a = c.point(-2, -2, h);
    const b = c.point(w + 2, -2, h);
    const front = c.point(w + 2, d + 2, h);
    const side = c.point(-2, d + 2, h);
    switch (p.shape) {
        .gable => {
            const lo = c.point(w / 2, -2, h + 11);
            const hi = c.point(w / 2, d + 2, h + 11);
            quad(a, lo, hi, side, color(p.roof, 1));
            quad(lo, b, front, hi, color(p.roof, 0.78));
            tri(side, hi, front, color(p.wall, 0.87));
        },
        .terrace => {
            c.slab(-2, -2, w + 4, d + 4, h, h + 2, p.roof, 1);
            c.slab(5, 4, w * 0.45, d * 0.48, h + 2, h + 6, p.wall, 0.9);
        },
        .tiered, .spire => {
            const peak = c.point(w / 2, d / 2, h + if (p.shape == .spire) @as(f32, 16) else 10);
            tri(side, peak, front, color(p.roof, 1));
            tri(b, front, peak, color(p.roof, 0.73));
            if (p.shape == .tiered) {
                c.slab(w * 0.27, d * 0.27, w * 0.46, d * 0.46, h + 6, h + 10, p.wall, 0.85);
                const cap = c.point(w / 2, d / 2, h + 16);
                const lip = c.point(w * 0.78, d * 0.78, h + 10);
                tri(c.point(w * 0.22, d * 0.78, h + 10), lip, cap, color(p.roof, 0.94));
                tri(c.point(w * 0.78, d * 0.22, h + 10), cap, lip, color(p.roof, 0.67));
            }
        },
    }
}

pub fn draw(theme: *const Theme, street: u8, r: rl.Rectangle) void {
    const scale = @min(r.width / 100, r.height / 88);
    const c: Canvas = .{ .scale = scale, .origin = .init(r.x + r.width / 2, r.y + r.height / 2 + 2 * scale) };
    var p = palette(theme.style.pattern);
    const lot = lotFor(street, theme.name);
    if (lot.floors >= 3 and lot.annex) p.shape = .terrace;
    const w = lot.width;
    const d = lot.depth;
    rl.drawEllipseV(c.point(11, 12, -6), 46 * scale, 19 * scale, rl.fade(.black, 0.10));
    c.slab(-12, -12, 48, 48, -5, 0, p.lawn, 1);
    c.slab(-12, 30, 48, 6, 0, 0.6, 0xdad0b9, 1);
    c.slab(31, -12, 5, 42, 0, 0.6, 0xdad0b9, 1);
    if (lot.annex) {
        c.slab(-8, 2, 8, 19, 0, 8, p.wall, 0.95);
        c.slab(-9, 1, 9, 21, 8, 10, p.roof, 0.9);
    } else c.tree(-8, 10, p.lawn);
    c.slab(0, 0, w, d, 0, lot.height, p.wall, lot.tint);
    for (0..lot.floors) |floor| {
        const z = 2 + 7 * f(floor);
        for (0..3) |col| {
            const x = 3 + (w - 9) * f(col) / 2;
            const top = z + if (col == 1 and floor == 0) @as(f32, 4.8) else 3.5;
            quad(c.point(x, d, top), c.point(x + 3, d, top), c.point(x + 3, d, z), c.point(x, d, z), color(0x355263, 1));
            rl.drawLineEx(c.point(x, d, top), c.point(x + 3, d, top), 0.7 * scale, color(0xffedce, 1));
        }
        for (0..2) |col| {
            const y = 4 + (d - 10) * f(col);
            quad(c.point(w, y, z + 3.5), c.point(w, y + 3.5, z + 3.5), c.point(w, y + 3.5, z), c.point(w, y, z), color(0x365467, 0.8));
        }
    }
    roof(c, w, d, lot.height, p);
    c.tree(24, 29, p.lawn);
}

test "street miniatures vary by city and street and stay within the platform" {
    try std.testing.expect(!std.meta.eql(lotFor(0, "Helsinki"), lotFor(0, "Tokyo")));
    try std.testing.expect(!std.meta.eql(lotFor(0, "Tokyo"), lotFor(9, "Tokyo")));
    for (@import("rules").themes) |theme| {
        for (0..theme.streets.len) |i| {
            const lot = lotFor(@intCast(i), theme.name);
            try std.testing.expect(lot.width < 31 and lot.depth < 30 and lot.height + 16 < 48);
        }
    }
}
