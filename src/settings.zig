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

    /// Whether the token travels unencrypted to another computer.
    pub fn tokenExposed(s: *const Settings) bool {
        if (s.getToken().len == 0) return false;
        const uri = std.Uri.parse(s.getUrl()) catch return false;
        if (!std.ascii.eqlIgnoreCase(uri.scheme, "http")) return false;
        var buf: [std.Io.net.HostName.max_len]u8 = undefined;
        const host = (uri.host orelse return false).toRaw(&buf) catch return true;
        for ([_][]const u8{ "localhost", "127.0.0.1", "[::1]" }) |local| if (std.ascii.eqlIgnoreCase(host, local)) return false;
        return true;
    }

    /// Removes a token that was entered for another server. Returns whether there was one.
    pub fn dropOldToken(s: *Settings, before: *const Settings) bool {
        if (s.getToken().len == 0 or !std.mem.eql(u8, s.getToken(), before.getToken())) return false;
        if (std.mem.eql(u8, s.getUrl(), before.getUrl())) return false;
        s.token = @splat(0);
        return true;
    }

    /// The defaults when nothing was saved yet. Fails when the saved file cannot be used.
    pub fn load(io: std.Io, gpa: std.mem.Allocator, env: *const EnvMap) !Settings {
        var dir = try openDir(io, gpa, env);
        defer dir.close(io);
        return read(io, gpa, dir);
    }

    pub fn save(s: *const Settings, io: std.Io, gpa: std.mem.Allocator, env: *const EnvMap) !void {
        var dir = try openDir(io, gpa, env);
        defer dir.close(io);
        try s.write(io, dir);
    }

    fn read(io: std.Io, gpa: std.mem.Allocator, dir: std.Io.Dir) !Settings {
        var buf: [8 * 1024]u8 = undefined;
        const json = dir.readFile(io, file_name, &buf) catch |err| return if (err == error.FileNotFound) .{} else err;
        const parsed = try std.json.parseFromSlice(Stored, gpa, json, .{ .ignore_unknown_fields = true });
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
        const private: std.Io.File.Permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600);
        // A new file each time, because an existing one would keep its permissions.
        var file = try dir.createFileAtomic(io, file_name, .{ .permissions = private, .replace = true });
        defer file.deinit(io);
        try file.file.writeStreamingAll(io, w.buffered());
        try file.replace(io);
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
    const path = std.Io.Dir.path;
    const parts: []const []const u8 = switch (builtin.os.tag) {
        .windows => &.{ env.get("APPDATA") orelse "", dir_name },
        .macos => &.{ env.get("HOME") orelse "", "Library/Application Support", dir_name },
        else => if (path.isAbsolute(env.get("XDG_CONFIG_HOME") orelse ""))
            &.{ env.get("XDG_CONFIG_HOME").?, dir_name }
        else
            &.{ env.get("HOME") orelse "", ".config", dir_name },
    };
    if (!path.isAbsolute(parts[0])) return error.NoSettingsDir;
    const full = try path.join(gpa, parts);
    defer gpa.free(full);
    return std.Io.Dir.cwd().createDirPathOpen(io, full, .{});
}

test "settings survive a save in a private file, and an unusable file is reported" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var s = try Settings.read(io, std.testing.allocator, tmp.dir);
    try std.testing.expect(s.complete());
    try tmp.dir.writeFile(io, .{ .sub_path = file_name, .data = "readable by everyone" });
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

test "a token is not carried over to another server" {
    const before: Settings = .{ .url = filled(256, "https://a.example"), .token = filled(512, "secret") };
    var s = before;
    try std.testing.expect(!s.dropOldToken(&before));
    s.url = filled(256, "https://b.example");
    s.token = filled(512, "new");
    try std.testing.expect(!s.dropOldToken(&before));
    s.token = before.token;
    try std.testing.expect(s.dropOldToken(&before));
    try std.testing.expectEqualStrings("", s.getToken());
}

test "only a token sent over plain HTTP to another computer is exposed" {
    const cases = [_]struct { []const u8, bool }{
        .{ "http://localhost:11434", false }, .{ "http://127.0.0.1:1", false },   .{ "http://[::1]:1", false },
        .{ "https://a.example", false },      .{ "http://192.168.1.5:80", true }, .{ "http://a.example", true },
    };
    inline for (cases) |case| {
        var s: Settings = .{ .url = filled(256, case[0]) };
        try std.testing.expect(!s.tokenExposed());
        s.token = filled(512, "secret");
        try std.testing.expectEqual(case[1], s.tokenExposed());
    }
}
