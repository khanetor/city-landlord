//! Where the AI model for computer players is, kept in a file between games.

const std = @import("std");
const builtin = @import("builtin");
const EnvMap = std.process.Environ.Map;

const dir_name = "city-landlord";
const file_name = "settings.json";

/// Zero-terminated, so the text boxes can edit them in place.
pub const Settings = struct {
    url: [256:0]u8 = filled(256, "http://localhost:11434"),
    /// Empty when the server needs none, like a local Ollama.
    token: [512:0]u8 = filled(512, ""),
    /// Chosen by comparing d1:3b, tev1:4b and d3:4b on simulated games.
    model: [64:0]u8 = filled(64, "d1:3b"),

    const Stored = struct { url: []const u8, token: []const u8, model: []const u8 };

    fn stored(s: *const Settings) Stored {
        return .{ .url = typed(&s.url), .token = typed(&s.token), .model = typed(&s.model) };
    }

    pub fn getUrl(s: *const Settings) []const u8 {
        return typed(&s.url);
    }

    pub fn getToken(s: *const Settings) []const u8 {
        return typed(&s.token);
    }

    pub fn getModel(s: *const Settings) []const u8 {
        return typed(&s.model);
    }

    pub fn complete(s: *const Settings) bool {
        return s.getUrl().len > 0 and s.getModel().len > 0;
    }

    /// The defaults when nothing usable was saved.
    pub fn load(io: std.Io, gpa: std.mem.Allocator, env: *const EnvMap) Settings {
        var dir = openDir(io, gpa, env) catch return .{};
        defer dir.close(io);
        return read(io, gpa, dir) catch .{};
    }

    pub fn save(s: *const Settings, io: std.Io, gpa: std.mem.Allocator, env: *const EnvMap) !void {
        var dir = try openDir(io, gpa, env);
        defer dir.close(io);
        try s.write(io, dir);
    }

    fn read(io: std.Io, gpa: std.mem.Allocator, dir: std.Io.Dir) !Settings {
        var buf: [8 * 1024]u8 = undefined;
        const parsed = try std.json.parseFromSlice(Stored, gpa, try dir.readFile(io, file_name, &buf), .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        var s: Settings = .{};
        inline for (.{ "url", "token", "model" }) |field| {
            const value = @field(parsed.value, field);
            const target = &@field(s, field);
            if (value.len > target.len) return error.TooLong;
            // A line break could add headers to the request.
            for (value) |c| if (std.ascii.isControl(c)) return error.ControlCharacter;
            target.* = @splat(0);
            @memcpy(target[0..value.len], value);
        }
        return s;
    }

    fn write(s: *const Settings, io: std.Io, dir: std.Io.Dir) !void {
        var buf: [8 * 1024]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        try std.json.Stringify.value(s.stored(), .{ .whitespace = .indent_2 }, &w);
        // Only the player may read the token.
        const private: std.Io.File.Permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600);
        try dir.writeFile(io, .{ .sub_path = file_name, .data = w.buffered(), .flags = .{ .permissions = private } });
    }
};

fn typed(buf: [:0]const u8) []const u8 {
    return std.mem.trim(u8, std.mem.sliceTo(buf, 0), " ");
}

fn filled(comptime n: usize, comptime s: []const u8) [n:0]u8 {
    var buf: [n:0]u8 = @splat(0);
    @memcpy(buf[0..s.len], s);
    return buf;
}

fn openDir(io: std.Io, gpa: std.mem.Allocator, env: *const EnvMap) !std.Io.Dir {
    const base: []const []const u8 = switch (builtin.os.tag) {
        .windows => &.{env.get("APPDATA") orelse return error.NoSettingsDir},
        .macos => &.{ env.get("HOME") orelse return error.NoSettingsDir, "Library", "Application Support" },
        else => if (env.get("XDG_CONFIG_HOME")) |config| &.{config} else &.{ env.get("HOME") orelse return error.NoSettingsDir, ".config" },
    };
    const parent = try std.Io.Dir.path.join(gpa, base);
    defer gpa.free(parent);
    const full = try std.Io.Dir.path.join(gpa, &.{ parent, dir_name });
    defer gpa.free(full);
    return std.Io.Dir.cwd().createDirPathOpen(io, full, .{});
}

test "settings survive a save, and an unusable file gives the defaults" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var s: Settings = .{};
    try std.testing.expect(s.complete());
    s.url = filled(256, "https://example.com ");
    s.token = filled(512, "se\"cret");
    try s.write(io, tmp.dir);
    const loaded = try Settings.read(io, std.testing.allocator, tmp.dir);
    try std.testing.expectEqualStrings("https://example.com", loaded.getUrl());
    try std.testing.expectEqualStrings("se\"cret", loaded.getToken());
    try std.testing.expectEqualStrings("d1:3b", loaded.getModel());
    if (builtin.os.tag != .windows) {
        const stat = try tmp.dir.statFile(io, file_name, .{});
        try std.testing.expectEqual(0o600, stat.permissions.toMode() & 0o777);
    }
    try tmp.dir.writeFile(io, .{ .sub_path = file_name, .data = "{\"url\":\"a\",\"token\":\"x\\ny\",\"model\":\"b\"}" });
    try std.testing.expectError(error.ControlCharacter, Settings.read(io, std.testing.allocator, tmp.dir));
    s.url = filled(256, "  ");
    try std.testing.expect(!s.complete());
}
