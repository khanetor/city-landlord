const std = @import("std");

pub const default_endpoint = "http://localhost:11434/v1/systemone";
pub const default_model = "d3";

pub const Config = struct {
    endpoint: []const u8 = default_endpoint,
    model: []const u8 = default_model,
};

pub const ChoiceAnswer = struct {
    choice: []const u8,
    confidence: f64 = 0,
};

pub const NoulAnswer = struct {
    noul: f64,
};

pub const ScoreAnswer = struct {
    score: f64,
    confidence: f64 = 0,
};

pub const Answer = union(enum) {
    choice: ChoiceAnswer,
    noul: NoulAnswer,
    score: ScoreAnswer,
};

pub const Criterion = struct {
    id: []const u8,
    description: []const u8,
};

pub const Question = union(enum) {
    choice: struct {
        instructions: []const u8,
        criteria: []const Criterion,
    },
    noul: struct {
        instructions: []const u8,
    },
    score: struct {
        instructions: []const u8,
        criteria: []const []const u8,
    },
};

pub const NamedQuestion = struct {
    name: []const u8,
    question: Question,
};

pub const Response = struct {
    answers: std.StringHashMap(Answer),
    arena: *std.heap.ArenaAllocator,

    pub fn deinit(r: *Response) void {
        const allocator = r.arena.child_allocator;
        r.arena.deinit();
        allocator.destroy(r.arena);
    }

    pub fn get(r: *const Response, name: []const u8) ?Answer {
        return r.answers.get(name);
    }
};

pub const Client = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    config: Config,
    http: std.http.Client,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, config: Config) Client {
        return .{
            .allocator = allocator,
            .io = io,
            .config = config,
            .http = .{ .allocator = allocator, .io = io },
        };
    }

    pub fn deinit(self: *Client) void {
        self.http.deinit();
    }

    /// Sends the state and questions to the Systemone endpoint and returns typed answers.
    /// Returns error on network failure, non-200 status, or malformed response.
    pub fn ask(
        self: *Client,
        state_json: []const u8,
        questions: []const NamedQuestion,
    ) !Response {
        const arena = try self.allocator.create(std.heap.ArenaAllocator);
        errdefer self.allocator.destroy(arena);
        arena.* = std.heap.ArenaAllocator.init(self.allocator);
        errdefer arena.deinit();
        const a = arena.allocator();

        const body = try buildRequest(a, self.config.model, state_json, questions);

        var response_writer: std.Io.Writer.Allocating = .init(a);

        const result = try self.http.fetch(.{
            .method = .POST,
            .location = .{ .url = self.config.endpoint },
            .headers = .{
                .content_type = .{ .override = "application/json" },
            },
            .payload = body,
            .response_writer = &response_writer.writer,
        });

        if (result.status != .ok) {
            return error.HttpError;
        }

        const answers = try parseResponse(a, response_writer.written());

        return .{ .answers = answers, .arena = arena };
    }
};

fn jsonEscape(allocator: std.mem.Allocator, s: []const u8) ![]u8 {
    return std.json.Stringify.valueAlloc(allocator, s, .{});
}

fn buildRequest(
    allocator: std.mem.Allocator,
    model: []const u8,
    state_json: []const u8,
    questions: []const NamedQuestion,
) ![]u8 {
    var buf = std.array_list.Managed(u8).init(allocator);

    try buf.appendSlice("{\"model\":");
    const model_json = try jsonEscape(allocator, model);
    try buf.appendSlice(model_json);
    try buf.appendSlice(",\"state\":");
    try buf.appendSlice(state_json);
    try buf.appendSlice(",\"questions\":{");

    for (questions, 0..) |nq, i| {
        if (i > 0) try buf.appendSlice(",");
        const name_json = try jsonEscape(allocator, nq.name);
        try buf.appendSlice(name_json);
        try buf.appendSlice(":");
        try writeQuestion(&buf, allocator, nq.question);
    }

    try buf.appendSlice("}}");
    return buf.toOwnedSlice();
}

fn writeQuestion(buf: *std.array_list.Managed(u8), allocator: std.mem.Allocator, q: Question) !void {
    switch (q) {
        .noul => |n| {
            try buf.appendSlice("{\"type\":\"noul\",\"instructions\":");
            const instr_json = try jsonEscape(allocator, n.instructions);
            try buf.appendSlice(instr_json);
            try buf.appendSlice("}");
        },
        .choice => |c| {
            try buf.appendSlice("{\"type\":\"choice\",\"instructions\":");
            const instr_json = try jsonEscape(allocator, c.instructions);
            try buf.appendSlice(instr_json);
            try buf.appendSlice(",\"criteria\":{");
            for (c.criteria, 0..) |crit, i| {
                if (i > 0) try buf.appendSlice(",");
                const id_json = try jsonEscape(allocator, crit.id);
                try buf.appendSlice(id_json);
                try buf.appendSlice(":");
                const desc_json = try jsonEscape(allocator, crit.description);
                try buf.appendSlice(desc_json);
            }
            try buf.appendSlice("}}");
        },
        .score => |s| {
            try buf.appendSlice("{\"type\":\"score\",\"instructions\":");
            const instr_json = try jsonEscape(allocator, s.instructions);
            try buf.appendSlice(instr_json);
            try buf.appendSlice(",\"criteria\":[");
            for (s.criteria, 0..) |crit, i| {
                if (i > 0) try buf.appendSlice(",");
                const crit_json = try jsonEscape(allocator, crit);
                try buf.appendSlice(crit_json);
            }
            try buf.appendSlice("]}");
        },
    }
}

fn parseResponse(allocator: std.mem.Allocator, body: []const u8) !std.StringHashMap(Answer) {
    var answers = std.StringHashMap(Answer).init(allocator);

    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, body, .{});
    defer parsed.deinit();

    const root = parsed.value;
    if (root != .object) return error.InvalidResponse;

    const answers_obj = root.object.get("answers") orelse return error.InvalidResponse;
    if (answers_obj != .object) return error.InvalidResponse;

    var it = answers_obj.object.iterator();
    while (it.next()) |entry| {
        const name = entry.key_ptr.*;
        const val = entry.value_ptr.*;
        if (val != .object) continue;

        const type_val = val.object.get("type") orelse continue;
        if (type_val != .string) continue;
        const type_str = type_val.string;

        if (std.mem.eql(u8, type_str, "noul")) {
            const noul_val = val.object.get("noul") orelse continue;
            if (noul_val != .float and noul_val != .integer) continue;
            const noul: f64 = if (noul_val == .float) noul_val.float else @as(f64, @floatFromInt(noul_val.integer));
            try answers.put(name, .{ .noul = .{ .noul = noul } });
        } else if (std.mem.eql(u8, type_str, "choice")) {
            const choice_val = val.object.get("choice") orelse continue;
            if (choice_val != .string) continue;
            var confidence: f64 = 0;
            if (val.object.get("confidence")) |conf| {
                if (conf == .float) confidence = conf.float else if (conf == .integer) confidence = @as(f64, @floatFromInt(conf.integer));
            }
            try answers.put(name, .{ .choice = .{
                .choice = choice_val.string,
                .confidence = confidence,
            } });
        } else if (std.mem.eql(u8, type_str, "score")) {
            const score_val = val.object.get("score") orelse continue;
            if (score_val != .float and score_val != .integer) continue;
            const score: f64 = if (score_val == .float) score_val.float else @as(f64, @floatFromInt(score_val.integer));
            var confidence: f64 = 0;
            if (val.object.get("confidence")) |conf| {
                if (conf == .float) confidence = conf.float else if (conf == .integer) confidence = @as(f64, @floatFromInt(conf.integer));
            }
            try answers.put(name, .{ .score = .{
                .score = score,
                .confidence = confidence,
            } });
        }
    }

    return answers;
}

const expect = std.testing.expect;

test "build request with noul question" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const questions = [_]NamedQuestion{
        .{ .name = "buy", .question = .{ .noul = .{ .instructions = "Should buy?" } } },
    };

    const body = try buildRequest(a, "d3", "{\"cash\":1500}", &questions);

    try expect(std.mem.indexOf(u8, body, "\"model\":\"d3\"") != null);
    try expect(std.mem.indexOf(u8, body, "\"type\":\"noul\"") != null);
    try expect(std.mem.indexOf(u8, body, "\"state\":{\"cash\":1500}") != null);
}

test "build request with choice question" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const criteria = [_]Criterion{
        .{ .id = "buy", .description = "Purchase the property" },
        .{ .id = "decline", .description = "Do not purchase" },
    };
    const questions = [_]NamedQuestion{
        .{ .name = "action", .question = .{ .choice = .{
            .instructions = "What should the player do?",
            .criteria = &criteria,
        } } },
    };

    const body = try buildRequest(a, "d3", "{}", &questions);

    try expect(std.mem.indexOf(u8, body, "\"type\":\"choice\"") != null);
    try expect(std.mem.indexOf(u8, body, "\"buy\":\"Purchase the property\"") != null);
}

test "build request with score question" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const questions = [_]NamedQuestion{
        .{ .name = "deal", .question = .{ .score = .{
            .instructions = "How good is this deal?",
            .criteria = &.{ "terrible", "bad", "fair", "good", "great" },
        } } },
    };

    const body = try buildRequest(a, "d3", "{}", &questions);

    try expect(std.mem.indexOf(u8, body, "\"type\":\"score\"") != null);
    try expect(std.mem.indexOf(u8, body, "\"terrible\"") != null);
}

test "parse noul response" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const body =
        \\{"model":"d3","answers":{"buy":{"type":"noul","noul":0.85}},"usage":{"input_tokens":100,"output_tokens":10}}
    ;

    var answers = try parseResponse(a, body);

    const answer = answers.get("buy") orelse return error.TestExpectedEqual;
    try expect(answer == .noul);
    try expect(answer.noul.noul > 0.8);
}

test "parse choice response" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const body =
        \\{"model":"d3","answers":{"action":{"type":"choice","choice":"buy","probabilities":{"buy":0.9,"decline":0.1},"confidence":0.88}},"usage":{"input_tokens":100,"output_tokens":10}}
    ;

    var answers = try parseResponse(a, body);

    const answer = answers.get("action") orelse return error.TestExpectedEqual;
    try expect(answer == .choice);
    try expect(std.mem.eql(u8, answer.choice.choice, "buy"));
    try expect(answer.choice.confidence > 0.8);
}

test "parse score response" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const body =
        \\{"model":"d3","answers":{"deal":{"type":"score","score":3.7,"legend":{"0":"terrible","1":"bad","2":"fair","3":"good","4":"great"},"probabilities":{"0":0.01,"1":0.05,"2":0.14,"3":0.5,"4":0.3},"confidence":0.72}},"usage":{"input_tokens":100,"output_tokens":10}}
    ;

    var answers = try parseResponse(a, body);

    const answer = answers.get("deal") orelse return error.TestExpectedEqual;
    try expect(answer == .score);
    try expect(answer.score.score > 3.0);
}

test "parse response with multiple answers" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const body =
        \\{"model":"d3","answers":{"jail_card":{"type":"noul","noul":0.3},"pay_fine":{"type":"noul","noul":0.7}},"usage":{"input_tokens":100,"output_tokens":10}}
    ;

    var answers = try parseResponse(a, body);

    const jail = answers.get("jail_card") orelse return error.TestExpectedEqual;
    try expect(jail == .noul);
    try expect(jail.noul.noul < 0.5);

    const fine = answers.get("pay_fine") orelse return error.TestExpectedEqual;
    try expect(fine == .noul);
    try expect(fine.noul.noul > 0.5);
}
