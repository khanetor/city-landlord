//! Asks a System One decision model over HTTP, without holding up the window.

const std = @import("std");
const max_request = @import("rules").bot.max_request;

const path = "/v1/systemone";
/// Loading a large model for the first time takes a while.
const timeout_seconds = 60;

pub const Answer = union(enum) {
    /// The key of the chosen option.
    choice: []const u8,
    /// Why there is no answer, in words for the player.
    failure: []const u8,
};

/// Runs one request at a time. Do not move it while a request runs.
pub const Client = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    /// The caller writes the request here before calling `ask`.
    body: [max_request]u8 = undefined,
    url: [320]u8 = undefined,
    authorization: [600]u8 = undefined,
    reply: [16 * 1024]u8 = undefined,
    reply_len: usize = 0,
    /// Holds the text of the latest answer.
    text: [160]u8 = undefined,
    pending: ?std.Io.Future(anyerror!std.http.Status) = null,
    done: std.atomic.Value(bool) = .init(false),
    started: std.Io.Timestamp = undefined,

    /// `url` is the address of the server, with or without the API path. An empty `token` sends none.
    pub fn ask(c: *Client, url: []const u8, token: []const u8, body_len: usize) !void {
        std.debug.assert(c.pending == null);
        const endpoint = try writeEndpoint(&c.url, url);
        const authorization: std.http.Client.Request.Headers.Value = if (token.len == 0) .default else .{
            .override = try std.fmt.bufPrint(&c.authorization, "Bearer {s}", .{token}),
        };
        c.done.store(false, .monotonic);
        c.started = std.Io.Clock.awake.now(c.io);
        c.pending = try c.io.concurrent(send, .{ c, endpoint, authorization, c.body[0..body_len] });
    }

    /// Not `http.fetch`, because Zig 0.17.1 panics there when a reply breaks off halfway.
    fn send(c: *Client, url: []const u8, authorization: std.http.Client.Request.Headers.Value, body: []u8) anyerror!std.http.Status {
        defer c.done.store(true, .release);
        const uri = try std.Uri.parse(url);
        if (!std.ascii.eqlIgnoreCase(uri.scheme, "http") and !std.ascii.eqlIgnoreCase(uri.scheme, "https")) return error.UnsupportedUriScheme;
        // A new connection each time: the server may have closed an idle one between turns.
        var http: std.http.Client = .{ .allocator = c.gpa, .io = c.io };
        defer http.deinit();
        var request = try http.request(.POST, uri, .{
            .redirect_behavior = .unhandled,
            .keep_alive = false,
            .headers = .{
                .content_type = .{ .override = "application/json" },
                .accept_encoding = .omit,
                .authorization = authorization,
            },
        });
        defer request.deinit();
        try request.sendBodyComplete(body);
        var response = try request.receiveHead(&.{});
        var transfer: [64]u8 = undefined;
        c.reply_len = try response.reader(&transfer).readSliceShort(&c.reply);
        return response.head.status;
    }

    /// The answer once it has arrived. The text is valid until the next request.
    pub fn poll(c: *Client) ?Answer {
        const pending = &(c.pending orelse return null);
        if (!c.done.load(.acquire)) {
            if (c.started.untilNow(c.io, .awake).toSeconds() < timeout_seconds) return null;
            c.cancel();
            return .{ .failure = std.fmt.comptimePrint("The server did not answer within {d} seconds.", .{timeout_seconds}) };
        }
        const result = pending.await(c.io);
        c.pending = null;
        const status = result catch |err| return .{ .failure = c.explain(err) };
        return c.read(status);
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
            error.ReadFailed, error.HttpConnectionClosing => "The server broke off its answer.",
            else => std.fmt.bufPrint(&c.text, "Could not reach the server ({s}).", .{@errorName(err)}) catch "Could not reach the server.",
        };
    }
};

fn writeEndpoint(buf: []u8, url: []const u8) ![]const u8 {
    const query = std.mem.indexOfScalar(u8, url, '?') orelse url.len;
    var base = std.mem.trimEnd(u8, url[0..query], "/");
    for ([_][]const u8{ path, "/v1" }) |end| if (std.mem.cutSuffix(u8, base, end)) |rest| {
        base = rest;
        break;
    };
    return std.fmt.bufPrint(buf, "{s}" ++ path ++ "{s}", .{ base, url[query..] });
}

const expectEqualStrings = std.testing.expectEqualStrings;

test "the API path is added only when it is missing" {
    var buf: [64]u8 = undefined;
    for ([_][]const u8{ "http://a:1", "http://a:1/", "http://a:1/v1", "http://a:1/v1/systemone" }) |url| {
        try expectEqualStrings("http://a:1/v1/systemone", try writeEndpoint(&buf, url));
    }
    try expectEqualStrings("http://a:1/v1/v1/systemone", try writeEndpoint(&buf, "http://a:1/v1/v1/systemone"));
    try expectEqualStrings("http://a:1/v1/systemone?b=/c", try writeEndpoint(&buf, "http://a:1/v1?b=/c"));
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
