//! Asks a System One decision model over HTTP, without holding up the window.

const std = @import("std");
const max_request = @import("rules").bot.max_request;
const Settings = @import("settings.zig").Settings;

const path = "/v1/systemone";
/// shortcut: later models are left out, raise it when a server has more.
const max_models = 256;
/// Loading a large model for the first time takes a while.
const timeout_seconds = 60;

pub const Answer = union(enum) {
    /// The key of the chosen option.
    choice: []const u8,
    /// Why there is no answer, in words for the player.
    failure: []const u8,
};

pub const Models = union(enum) {
    /// As zero-terminated strings, for the list on the settings screen. Never empty.
    names: [][*:0]u8,
    /// Why there are none, in words for the player.
    failure: []const u8,
};

/// Runs one request at a time. Do not move it while a request runs.
pub const Client = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    /// The caller writes the request here before calling `ask`.
    body: [max_request]u8 = undefined,
    url: [320]u8 = undefined,
    fallback_url: [320]u8 = undefined,
    authorization: [600]u8 = undefined,
    reply: [128 * 1024]u8 = undefined,
    reply_len: usize = 0,
    /// Holds the text of the latest answer.
    text: [160]u8 = undefined,
    /// The models the server listed last.
    names: [max_models]@FieldType(Settings, "model") = undefined,
    name_list: [max_models][*:0]u8 = undefined,
    pending: ?std.Io.Future(anyerror!std.http.Status) = null,
    done: std.atomic.Value(bool) = .init(false),
    started: std.Io.Timestamp = undefined,

    /// `url` is the address of the server, with or without the API path. An empty `token` sends none.
    pub fn ask(c: *Client, url: []const u8, token: []const u8, body_len: usize) !void {
        const endpoint = try writeEndpoint(&c.url, url, path);
        try c.begin(endpoint, endpoint, token, c.body[0..body_len]);
    }

    /// Asks which models the server has. Get them with `pollModels`.
    pub fn askModels(c: *Client, url: []const u8, token: []const u8) !void {
        // Only Ollama's own list says which models can make decisions.
        const endpoint = try writeEndpoint(&c.url, url, "/api/tags");
        try c.begin(endpoint, try writeEndpoint(&c.fallback_url, url, "/v1/models"), token, null);
    }

    fn begin(c: *Client, url: []const u8, fallback_url: []const u8, token: []const u8, body: ?[]u8) !void {
        std.debug.assert(c.pending == null);
        const authorization: std.http.Client.Request.Headers.Value = if (token.len == 0) .default else .{
            .override = try std.fmt.bufPrint(&c.authorization, "Bearer {s}", .{token}),
        };
        c.done.store(false, .monotonic);
        c.started = std.Io.Clock.awake.now(c.io);
        c.pending = try c.io.concurrent(run, .{ c, url, fallback_url, authorization, body });
    }

    fn run(c: *Client, url: []const u8, fallback_url: []const u8, authorization: std.http.Client.Request.Headers.Value, body: ?[]u8) anyerror!std.http.Status {
        defer c.done.store(true, .release);
        const status = try c.send(url, authorization, body);
        return if (body == null and status != .ok) c.send(fallback_url, authorization, null) else status;
    }

    /// Not `http.fetch`, because Zig 0.17.1 panics there when a reply breaks off halfway.
    fn send(c: *Client, url: []const u8, authorization: std.http.Client.Request.Headers.Value, body: ?[]u8) anyerror!std.http.Status {
        const uri = try std.Uri.parse(url);
        if (!std.ascii.eqlIgnoreCase(uri.scheme, "http") and !std.ascii.eqlIgnoreCase(uri.scheme, "https")) return error.UnsupportedUriScheme;
        // A new connection each time: the server may have closed an idle one between turns.
        var http: std.http.Client = .{ .allocator = c.gpa, .io = c.io };
        defer http.deinit();
        var request = try http.request(if (body == null) .GET else .POST, uri, .{
            .redirect_behavior = .unhandled,
            .keep_alive = false,
            .headers = .{
                .content_type = .{ .override = "application/json" },
                .accept_encoding = .omit,
                .authorization = authorization,
            },
        });
        defer request.deinit();
        if (body) |b| try request.sendBodyComplete(b) else try request.sendBodiless();
        var response = try request.receiveHead(&.{});
        var transfer: [64]u8 = undefined;
        c.reply_len = try response.reader(&transfer).readSliceShort(&c.reply);
        return response.head.status;
    }

    /// The answer once it has arrived. The text is valid until the next request.
    pub fn poll(c: *Client) ?Answer {
        const status = (c.finished() orelse return null) catch |err| return .{ .failure = c.explain(err) };
        return c.read(status);
    }

    /// The models once the server has listed them. They are valid until the next `askModels`.
    pub fn pollModels(c: *Client) ?Models {
        const status = (c.finished() orelse return null) catch |err| return .{ .failure = c.explain(err) };
        return c.readModels(status);
    }

    fn finished(c: *Client) ?anyerror!std.http.Status {
        const pending = &(c.pending orelse return null);
        if (!c.done.load(.acquire)) {
            if (c.started.untilNow(c.io, .awake).toSeconds() < timeout_seconds) return null;
            c.cancel();
            return error.Timeout;
        }
        defer c.pending = null;
        return pending.await(c.io);
    }

    pub fn cancel(c: *Client) void {
        if (c.pending) |*pending| _ = pending.cancel(c.io) catch {};
        c.pending = null;
    }

    fn read(c: *Client, status: std.http.Status) Answer {
        const Reply = struct {
            answers: ?struct { move: struct { choice: []const u8 } } = null,
            @"error": std.json.Value = .null,
        };
        const parsed = std.json.parseFromSlice(Reply, c.gpa, c.reply[0..c.reply_len], .{ .ignore_unknown_fields = true }) catch null;
        defer if (parsed) |p| p.deinit();
        if (parsed) |p| {
            if (status == .ok) if (p.value.answers) |answers| return .{ .choice = c.keep(answers.move.choice) };
            const message = switch (p.value.@"error") {
                .object => |o| o.get("message") orelse .null,
                else => |v| v,
            };
            if (message == .string) return .{ .failure = c.keep(message.string) };
        }
        if (status == .ok) return .{ .failure = "The server's answer is incomplete or not from a System One model." };
        return .{ .failure = std.fmt.bufPrint(&c.text, "The server answered with HTTP status {d}.", .{@backingInt(status)}) catch unreachable };
    }

    fn readModels(c: *Client, status: std.http.Status) Models {
        const Reply = struct {
            /// From Ollama.
            models: ?[]const struct { name: []const u8, capabilities: ?[]const []const u8 = null } = null,
            /// From servers that follow OpenAI.
            data: ?[]const struct { id: []const u8 } = null,
        };
        const unlisted: Models = .{ .failure = "This server does not list its models. Type the name of one." };
        if (status == .not_found) return unlisted;
        if (status != .ok) return .{ .failure = c.read(status).failure };
        const parsed = std.json.parseFromSlice(Reply, c.gpa, c.reply[0..c.reply_len], .{ .ignore_unknown_fields = true }) catch return unlisted;
        defer parsed.deinit();
        var count: usize = 0;
        for (parsed.value.models orelse &.{}) |model| {
            // Older versions of Ollama leave the capabilities out.
            const can_decide = if (model.capabilities) |capabilities| for (capabilities) |capability| {
                if (std.mem.eql(u8, capability, "decision")) break true;
            } else false else true;
            if (can_decide) c.addName(&count, model.name);
        }
        for (parsed.value.data orelse &.{}) |model| c.addName(&count, model.id);
        if (count == 0) return .{ .failure = "This server has no decision models. For a local Ollama, run: ollama pull d1:3b" };
        return .{ .names = c.name_list[0..count] };
    }

    /// Leaves out names the settings cannot hold.
    fn addName(c: *Client, count: *usize, name: []const u8) void {
        if (count.* == max_models or name.len == 0 or name.len > c.names[0].len) return;
        for (name) |char| if (std.ascii.isControl(char)) return;
        const slot = &c.names[count.*];
        slot.* = @splat(0);
        @memcpy(slot[0..name.len], name);
        c.name_list[count.*] = slot;
        count.* += 1;
    }

    fn keep(c: *Client, s: []const u8) []const u8 {
        const len = @min(s.len, c.text.len);
        @memcpy(c.text[0..len], s[0..len]);
        return c.text[0..len];
    }

    pub fn explain(c: *Client, err: anyerror) []const u8 {
        return switch (err) {
            error.InvalidFormat, error.UnexpectedCharacter, error.InvalidPort, error.UnsupportedUriScheme, error.UriMissingHost, error.InvalidHostName, error.NoSpaceLeft => "The URL is not valid. It should look like http://localhost:11434.",
            error.ConnectionRefused => "No server is running at this URL.",
            error.UnknownHostName => "This URL's server name does not exist, or you are offline.",
            error.Timeout => std.fmt.comptimePrint("The server did not answer within {d} seconds.", .{timeout_seconds}),
            error.ReadFailed, error.HttpConnectionClosing => "The server broke off its answer.",
            else => std.fmt.bufPrint(&c.text, "Could not reach the server ({s}).", .{@errorName(err)}) catch "Could not reach the server.",
        };
    }
};

fn writeEndpoint(buf: []u8, url: []const u8, api_path: []const u8) ![]const u8 {
    const query = std.mem.indexOfScalar(u8, url, '?') orelse url.len;
    var base = std.mem.trimEnd(u8, url[0..query], "/");
    for ([_][]const u8{ path, "/v1" }) |end| if (std.mem.cutSuffix(u8, base, end)) |rest| {
        base = rest;
        break;
    };
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ base, api_path, url[query..] });
}

const expectEqualStrings = std.testing.expectEqualStrings;

test "the API path is added only when it is missing" {
    var buf: [64]u8 = undefined;
    for ([_][]const u8{ "http://a:1", "http://a:1/", "http://a:1/v1", "http://a:1/v1/systemone" }) |url| {
        try expectEqualStrings("http://a:1/v1/systemone", try writeEndpoint(&buf, url, path));
    }
    try expectEqualStrings("http://a:1/v1/v1/systemone", try writeEndpoint(&buf, "http://a:1/v1/v1/systemone", path));
    try expectEqualStrings("http://a:1/v1/systemone?b=/c", try writeEndpoint(&buf, "http://a:1/v1?b=/c", path));
}

test "answers and server errors are read from the reply" {
    var c: Client = .{ .io = std.testing.io, .gpa = std.testing.allocator };
    const cases = [_]struct { std.http.Status, []const u8, Answer }{
        .{
            .ok,
            \\{"model":"d1","answers":{"move":{"type":"choice","choice":"buy_0","probabilities":{"buy_0":1},"confidence":1}},"usage":{}}
            ,
            .{ .choice = "buy_0" },
        },
        .{
            .not_found,
            \\{"error":"model 'x' not found"}
            ,
            .{ .failure = "model 'x' not found" },
        },
        .{
            .unauthorized,
            \\{"error":{"message":"bad token"}}
            ,
            .{ .failure = "bad token" },
        },
        .{ .bad_gateway, "<html>", .{ .failure = "The server answered with HTTP status 502." } },
        .{ .ok, "{}", .{ .failure = "The server's answer is incomplete or not from a System One model." } },
    };
    for (cases) |case| {
        const status, const body, const expected = case;
        @memcpy(c.reply[0..body.len], body);
        c.reply_len = body.len;
        const answer = c.read(status);
        try std.testing.expectEqual(std.meta.activeTag(expected), std.meta.activeTag(answer));
        switch (expected) {
            inline else => |text, tag| try expectEqualStrings(text, @field(answer, @tagName(tag))),
        }
    }
}

test "only models that can make decisions are listed, when the server says which" {
    const c = try std.testing.allocator.create(Client);
    defer std.testing.allocator.destroy(c);
    c.* = .{ .io = std.testing.io, .gpa = std.testing.allocator };
    const long: [65]u8 = @splat('x');
    const cases = [_]struct { std.http.Status, []const u8, []const []const u8 }{
        .{ .ok, "{\"models\":[{\"name\":\"chat\",\"capabilities\":[\"completion\"]},{\"name\":\"d1:3b\",\"size\":1,\"capabilities\":[\"vision\",\"decision\"]},{\"name\":\"old\"}]}", &.{ "d1:3b", "old" } },
        .{ .ok, "{\"object\":\"list\",\"data\":[{\"id\":\"a\"},{\"id\":\"" ++ long ++ "\"},{\"id\":\"b\\n\"},{\"id\":\"c\"}]}", &.{ "a", "c" } },
        .{ .ok, "{\"data\":null}", &.{} },
        .{ .ok, "<html>", &.{} },
        .{ .not_found, "{}", &.{} },
        .{ .unauthorized, "{\"error\":\"bad token\"}", &.{} },
    };
    for (cases) |case| {
        const status, const body, const expected = case;
        @memcpy(c.reply[0..body.len], body);
        c.reply_len = body.len;
        switch (c.readModels(status)) {
            .names => |names| {
                try std.testing.expectEqual(expected.len, names.len);
                for (expected, names) |want, got| try expectEqualStrings(want, std.mem.span(got));
            },
            .failure => try std.testing.expectEqual(0, expected.len),
        }
    }
    try expectEqualStrings("bad token", c.readModels(.unauthorized).failure);
}

test "requests carry the token, and a server that breaks off, stays silent or is gone does no harm" {
    const io = std.testing.io;
    var address: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try address.listen(io, .{});
    var listening = true;
    defer if (listening) server.deinit(io);
    var url_buf: [64]u8 = undefined;
    const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}", .{server.socket.address.getPort()});
    var c: Client = .{ .io = io, .gpa = std.testing.allocator };
    defer c.cancel();
    c.body[0..2].* = "{}".*;

    const body = "{\"answers\":{\"move\":{\"choice\":\"roll_0\"}}}";
    for ([_]usize{ body.len, 10 }) |sent| {
        var serving = try io.concurrent(serveOne, .{ io, &server, body.len, body[0..sent] });
        defer serving.cancel(io) catch {};
        try c.ask(url, "secret", 2);
        const expected = if (sent == body.len) "roll_0" else "The server's answer is incomplete or not from a System One model.";
        try expectEqualStrings(expected, switch (try wait(&c)) {
            inline else => |text| text,
        });
        try serving.await(io);
    }

    // Canceled after the headers and half an answer have arrived.
    var stalling = try io.concurrent(serveOne, .{ io, &server, 1000, body });
    try c.ask(url, "secret", 2);
    try stalling.await(io);
    c.cancel();

    server.deinit(io);
    listening = false;
    try c.ask(url, "", 2);
    try expectEqualStrings("No server is running at this URL.", (try wait(&c)).failure);
    try c.ask("ws://127.0.0.1", "", 2);
    try std.testing.expect(std.mem.startsWith(u8, (try wait(&c)).failure, "The URL is not valid."));
}

/// Answers one request, but may promise more bytes than it sends.
fn serveOne(io: std.Io, server: *std.Io.net.Server, promised: usize, body: []const u8) anyerror!void {
    var stream = try server.accept(io);
    defer stream.close(io);
    var in: [2048]u8 = undefined;
    var out: [256]u8 = undefined;
    var reader = stream.reader(io, &in);
    var writer = stream.writer(io, &out);
    var http: std.http.Server = .init(&reader.interface, &writer.interface);
    var request = try http.receiveHead();
    try expectEqualStrings("/v1/systemone", request.head.target);
    var headers = request.iterateHeaders();
    const token = while (headers.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "authorization")) break h.value;
    } else "";
    try expectEqualStrings("Bearer secret", token);
    try writer.interface.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\n\r\n{s}", .{ promised, body });
    try writer.interface.flush();
}

fn wait(c: *Client) !Answer {
    for (0..500) |_| {
        if (c.poll()) |answer| return answer;
        try c.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}
