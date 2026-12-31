//! Fits the fixed layout into a window of any size, and switches fullscreen.

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");

/// The size every screen is laid out for.
pub const width = 1280;
pub const height = 800;

// Part of raylib, which does not tell the size that pointer positions are measured in.
extern fn glfwGetCurrentContext() ?*anyopaque;
extern fn glfwGetWindowSize(window: ?*anyopaque, w: *c_int, h: *c_int) void;

// The Objective-C runtime, only used on macOS.
extern fn objc_msgSend() void;
extern fn sel_registerName(name: [*:0]const u8) ?*anyopaque;

/// Shows the layout in the middle, as large as fits.
fn fit(w: i32, h: i32) rl.Camera2D {
    const size: rl.Vector2 = .init(@floatFromInt(w), @floatFromInt(h));
    const zoom = @min(size.x / width, size.y / height);
    return .{
        .offset = .init((size.x - width * zoom) / 2, (size.y - height * zoom) / 2),
        .target = .init(0, 0),
        .rotation = 0,
        .zoom = zoom,
    };
}

pub fn camera() rl.Camera2D {
    return fit(rl.getRenderWidth(), rl.getRenderHeight());
}

/// The whole window in layout coordinates, so with the space around the layout.
pub fn area() rl.Rectangle {
    const view = camera();
    const x = view.offset.x / view.zoom;
    const y = view.offset.y / view.zoom;
    return .init(-x, -y, width + 2 * x, height + 2 * y);
}

/// Makes pointer positions match the layout. Needed every frame, because raylib changes this when the size changes.
pub fn trackPointer() void {
    var w: c_int = 0;
    var h: c_int = 0;
    glfwGetWindowSize(glfwGetCurrentContext(), &w, &h);
    const view = fit(w, h);
    rl.setMouseOffset(@round(-view.offset.x), @round(-view.offset.y));
    rl.setMouseScale(1 / view.zoom, 1 / view.zoom);
}

pub fn isFullscreen() bool {
    if (builtin.os.tag == .macos) {
        const styleMask: *const fn (?*anyopaque, ?*anyopaque) callconv(.c) usize = @ptrCast(&objc_msgSend);
        const full_screen = 1 << 14;
        return styleMask(rl.getWindowHandle(), sel_registerName("styleMask")) & full_screen != 0;
    } else return rl.isWindowState(.{ .borderless_windowed_mode = true });
}

/// Do not call while drawing.
pub fn toggleFullscreen() void {
    if (builtin.os.tag == .macos) {
        // raylib would switch a Retina screen to a blurry resolution, for all apps.
        const toggle: *const fn (?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.c) void = @ptrCast(&objc_msgSend);
        toggle(rl.getWindowHandle(), sel_registerName("toggleFullScreen:"), null);
    } else rl.toggleBorderlessWindowed();
}

test "the layout fills any window without going over its edges" {
    try std.testing.expectEqual(1, fit(width, height).zoom);
    for ([_][2]f32{ .{ 1280, 800 }, .{ 3456, 2160 }, .{ 3840, 2160 }, .{ 1024, 768 }, .{ 1080, 1920 } }) |size| {
        const view = fit(@round(size[0]), @round(size[1]));
        const w = width * view.zoom;
        const h = height * view.zoom;
        try std.testing.expectApproxEqAbs(0, @min(size[0] - w, size[1] - h), 0.01);
        try std.testing.expectApproxEqAbs(size[0], 2 * view.offset.x + w, 0.01);
        try std.testing.expectApproxEqAbs(size[1], 2 * view.offset.y + h, 0.01);
    }
}
