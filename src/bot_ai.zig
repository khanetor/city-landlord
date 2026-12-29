const std = @import("std");
const rules = @import("rules");
const jev = @import("jev.zig");

const Game = rules.Game;
const squares = rules.board.squares;
const Trade = rules.Trade;

/// Attempts one AI-driven action for the current bot player.
/// Falls back to the rule-based botStep() on any error.
pub fn step(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) void {
    stepInner(g, client, allocator) catch {
        g.botStep();
    };
}

fn stepInner(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) !void {
    const p = g.me();

    if (p.cash < 0) return resolveDebt(g, client, allocator);

    if (tryBuildOrRedeem(g, client, allocator)) return;

    switch (g.phase) {
        .buy => return buyDecision(g, client, allocator),
        .roll => return rollDecision(g, client, allocator),
        .done => return doneDecision(g, client, allocator),
        .over => {},
    }
}

const Action = union(enum) {
    sell: u8,
    mortgage: u8,
    bankrupt,
};

fn resolveDebt(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const state = try serializeState(g, a);
    defer a.free(state);

    var options = std.array_list.Managed(jev.Criterion).init(a);
    var actions = std.array_list.Managed(Action).init(a);

    for (0..40) |i| {
        const sq: u8 = @intCast(i);
        if (g.canSell(sq)) {
            const id = try std.fmt.allocPrint(a, "sell_{d}", .{sq});
            const desc = try std.fmt.allocPrint(a, "Sell a building on {s} for {s}{d}", .{
                g.squareName(sq), g.theme.currency, @divExact(squares[sq].house_cost, 2),
            });
            try options.append(.{ .id = id, .description = desc });
            try actions.append(.{ .sell = sq });
        }
        if (g.canMortgage(sq)) {
            const id = try std.fmt.allocPrint(a, "mortgage_{d}", .{sq});
            const desc = try std.fmt.allocPrint(a, "Mortgage {s} for {s}{d}", .{
                g.squareName(sq), g.theme.currency, @divExact(squares[sq].price, 2),
            });
            try options.append(.{ .id = id, .description = desc });
            try actions.append(.{ .mortgage = sq });
        }
    }

    if (g.canGoBankrupt()) {
        try options.append(.{ .id = "bankrupt", .description = "Declare bankruptcy" });
        try actions.append(.bankrupt);
    }

    if (options.items.len == 0) {
        g.botStep();
        return;
    }

    const questions = [_]jev.NamedQuestion{
        .{ .name = "action", .question = .{ .choice = .{
            .instructions = "The player owes money and must raise cash. Which action should they take?",
            .criteria = options.items,
        } } },
    };

    var resp = try client.ask(state, &questions);
    defer resp.deinit();

    const answer = resp.get("action") orelse {
        g.botStep();
        return;
    };
    if (answer != .choice) {
        g.botStep();
        return;
    }

    const chosen = answer.choice.choice;
    for (actions.items, options.items) |action, opt| {
        if (std.mem.eql(u8, chosen, opt.id)) {
            switch (action) {
                .sell => |sq| g.sell(sq),
                .mortgage => |sq| g.mortgage(sq),
                .bankrupt => g.goBankrupt(),
            }
            return;
        }
    }

    g.botStep();
}

fn buyDecision(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const state = try serializeState(g, a);
    defer a.free(state);

    const sq = g.me().pos;
    const s = squares[sq];

    const criteria = [_]jev.Criterion{
        .{ .id = "buy", .description = try std.fmt.allocPrint(a, "Buy {s} for {s}{d}", .{ g.squareName(sq), g.theme.currency, s.price }) },
        .{ .id = "decline", .description = "Do not buy and end the turn" },
    };

    const questions = [_]jev.NamedQuestion{
        .{ .name = "action", .question = .{ .choice = .{
            .instructions = "The player landed on an unowned property. Should they buy it? Consider their cash, the property's value, and whether it completes a colour group.",
            .criteria = &criteria,
        } } },
    };

    var resp = client.ask(state, &questions) catch {
        g.botStep();
        return;
    };
    defer resp.deinit();

    const answer = resp.get("action") orelse {
        g.botStep();
        return;
    };
    if (answer != .choice) {
        g.botStep();
        return;
    }

    if (std.mem.eql(u8, answer.choice.choice, "buy") and g.canBuy()) {
        g.buy();
    } else {
        g.decline();
    }
}

fn rollDecision(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) !void {
    const p = g.me();

    if (p.jail_turn > 0) {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const a = arena.allocator();

        const state = try serializeState(g, a);
        defer a.free(state);

        var questions = std.array_list.Managed(jev.NamedQuestion).init(a);

        if (g.canUseJailCard()) {
            try questions.append(.{ .name = "jail_card", .question = .{ .noul = .{
                .instructions = "The player is in jail and holds a get-out-of-jail card. Should they use it now?",
            } } });
        }
        if (g.canPayFine()) {
            try questions.append(.{ .name = "pay_fine", .question = .{ .noul = .{
                .instructions = "The player is in jail. Should they pay the fine to leave immediately rather than risk staying?",
            } } });
        }

        if (questions.items.len > 0) {
            var resp = client.ask(state, questions.items) catch {
                g.botStep();
                return;
            };
            defer resp.deinit();

            if (resp.get("jail_card")) |answer| {
                if (answer == .noul and answer.noul.noul > 0.5 and g.canUseJailCard()) {
                    g.useJailCard();
                    return;
                }
            }
            if (resp.get("pay_fine")) |answer| {
                if (answer == .noul and answer.noul.noul > 0.5 and g.canPayFine()) {
                    g.payFine();
                    return;
                }
            }
        }
    }

    g.roll();
}

fn doneDecision(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const state = try serializeState(g, a);
    defer a.free(state);

    const questions = [_]jev.NamedQuestion{
        .{ .name = "trade", .question = .{ .noul = .{
            .instructions = "Should the player try to negotiate a property trade with another player this turn? Consider whether they are close to completing a colour group.",
        } } },
    };

    var resp = client.ask(state, &questions) catch {
        g.endTurn();
        return;
    };
    defer resp.deinit();

    const answer = resp.get("trade") orelse {
        g.endTurn();
        return;
    };

    if (answer == .noul and answer.noul.noul > 0.6) {
        if (tryTradeOffer(g, client, allocator)) return;
    }

    g.endTurn();
}

const BuildAction = union(enum) {
    build: u8,
    redeem: u8,
    skip,
};

fn tryBuildOrRedeem(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var options = std.array_list.Managed(jev.Criterion).init(a);
    var actions = std.array_list.Managed(BuildAction).init(a);

    for (0..40) |i| {
        const sq: u8 = @intCast(i);
        if (g.canBuild(sq)) {
            const id = std.fmt.allocPrint(a, "build_{d}", .{sq}) catch continue;
            const desc = std.fmt.allocPrint(a, "Build on {s} ({s}{d})", .{
                g.squareName(sq), g.theme.currency, squares[sq].house_cost,
            }) catch continue;
            options.append(.{ .id = id, .description = desc }) catch continue;
            actions.append(.{ .build = sq }) catch continue;
        }
        if (g.canRedeem(sq)) {
            const id = std.fmt.allocPrint(a, "redeem_{d}", .{sq}) catch continue;
            const desc = std.fmt.allocPrint(a, "Pay off mortgage on {s} ({s}{d})", .{
                g.squareName(sq), g.theme.currency, Game.redeemCost(sq),
            }) catch continue;
            options.append(.{ .id = id, .description = desc }) catch continue;
            actions.append(.{ .redeem = sq }) catch continue;
        }
    }

    if (options.items.len == 0) return false;

    options.append(.{ .id = "skip", .description = "Do nothing and continue" }) catch return false;
    actions.append(.skip) catch return false;

    const state = serializeState(g, a) catch return false;
    defer a.free(state);

    const questions = [_]jev.NamedQuestion{
        .{ .name = "action", .question = .{ .choice = .{
            .instructions = "The player can build houses or pay off mortgages. What should they do? Consider their cash reserves and strategic position.",
            .criteria = options.items,
        } } },
    };

    var resp = client.ask(state, &questions) catch return false;
    defer resp.deinit();

    const answer = resp.get("action") orelse return false;
    if (answer != .choice) return false;

    const chosen = answer.choice.choice;
    if (std.mem.eql(u8, chosen, "skip")) return false;

    for (actions.items, options.items) |action, opt| {
        if (std.mem.eql(u8, chosen, opt.id)) {
            switch (action) {
                .build => |sq| g.build(sq),
                .redeem => |sq| g.redeem(sq),
                .skip => return false,
            }
            return true;
        }
    }

    return false;
}

fn tryTradeOffer(g: *Game, client: *jev.Client, allocator: std.mem.Allocator) bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var targets = std.array_list.Managed(jev.Criterion).init(a);
    var target_sq = std.array_list.Managed(u8).init(a);
    var target_owner = std.array_list.Managed(u8).init(a);

    for (g.lots, squares, 0..) |lot, s, sq| {
        const owner = lot.owner orelse continue;
        if (owner == g.current) continue;
        if (g.players[owner].bankrupt) continue;
        if (!s.ownable()) continue;

        const held = countGroup(g, g.current, s.group);
        if (held == 0) continue;
        if (held < countGroup(g, owner, s.group)) continue;

        const id = std.fmt.allocPrint(a, "sq_{d}", .{sq}) catch continue;
        const desc = std.fmt.allocPrint(a, "Offer to buy {s} from {s}", .{
            g.squareName(@intCast(sq)), g.players[owner].name,
        }) catch continue;
        targets.append(.{ .id = id, .description = desc }) catch continue;
        target_sq.append(@intCast(sq)) catch continue;
        target_owner.append(owner) catch continue;
    }

    if (targets.items.len == 0) return false;

    targets.append(.{ .id = "none", .description = "Do not make an offer" }) catch return false;

    const state = serializeState(g, a) catch return false;
    defer a.free(state);

    const questions = [_]jev.NamedQuestion{
        .{ .name = "target", .question = .{ .choice = .{
            .instructions = "Which property should the player try to acquire via trade?",
            .criteria = targets.items,
        } } },
    };

    var resp = client.ask(state, &questions) catch return false;
    defer resp.deinit();

    const answer = resp.get("target") orelse return false;
    if (answer != .choice) return false;

    const chosen = answer.choice.choice;
    if (std.mem.eql(u8, chosen, "none")) return false;

    for (target_sq.items, target_owner.items, targets.items) |sq, owner, opt| {
        if (!std.mem.eql(u8, chosen, opt.id)) continue;

        const price_q = [_]jev.NamedQuestion{
            .{ .name = "price", .question = .{ .score = .{
                .instructions = "How much should the player offer for this property? Consider its base value, the buyer's cash, and how much completing the set is worth.",
                .criteria = &.{ "very low", "low", "fair", "high", "very high" },
            } } },
        };

        var price_resp = client.ask(state, &price_q) catch return false;
        defer price_resp.deinit();

        const price_answer = price_resp.get("price") orelse return false;
        if (price_answer != .score) return false;

        const base_price = squares[sq].price;
        const offer_cash: i32 = @intFromFloat(@as(f64, @floatFromInt(base_price)) * (0.5 + price_answer.score.score * 0.3));

        var t: Trade = .{ .to = owner, .cash = offer_cash };
        t.lots[sq] = true;

        if (!g.canTrade(t)) return false;

        if (g.players[owner].bot) {
            if (g.botAccepts(t)) {
                g.trade(t);
                return true;
            }
        } else {
            g.offer = t;
            return true;
        }
        return false;
    }

    return false;
}

fn countGroup(g: *const Game, player: u8, group: u8) u8 {
    var n: u8 = 0;
    for (g.lots, squares) |lot, s| {
        n += @intFromBool(s.ownable() and s.group == group and lot.owner == player);
    }
    return n;
}

fn serializeState(g: *const Game, allocator: std.mem.Allocator) ![]u8 {
    var buf = std.array_list.Managed(u8).init(allocator);

    try buf.appendSlice("{\"phase\":");
    try appendJsonString(&buf, allocator, @tagName(g.phase));
    try buf.appendSlice(",\"current\":");
    try buf.print("{d}", .{g.current});
    try buf.appendSlice(",\"dice\":[");
    try buf.print("{d},{d}", .{ g.dice[0], g.dice[1] });
    try buf.appendSlice("]");

    try buf.appendSlice(",\"players\":[");
    for (g.players[0..g.count], 0..) |p, i| {
        if (i > 0) try buf.appendSlice(",");
        try buf.appendSlice("{\"name\":");
        try appendJsonString(&buf, allocator, p.name);
        try buf.print(",\"cash\":{d},\"pos\":{d},\"bot\":{},\"bankrupt\":{},\"in_jail\":{},\"jail_cards\":{d}}}", .{
            p.cash, p.pos, p.bot, p.bankrupt, p.jail_turn > 0, p.jail_cards,
        });
    }
    try buf.appendSlice("]");

    try buf.appendSlice(",\"properties\":[");
    var first = true;
    for (g.lots, squares, 0..) |lot, s, sq| {
        if (!s.ownable()) continue;
        if (!first) try buf.appendSlice(",");
        first = false;
        try buf.print("{{\"sq\":{d},\"name\":", .{sq});
        try appendJsonString(&buf, allocator, g.squareName(@intCast(sq)));
        try buf.appendSlice(",\"kind\":");
        try appendJsonString(&buf, allocator, @tagName(s.kind));
        try buf.print(",\"group\":{d},\"price\":{d},\"house_cost\":{d},\"owner\":", .{ s.group, s.price, s.house_cost });
        if (lot.owner) |o| {
            try appendJsonString(&buf, allocator, g.players[o].name);
        } else {
            try buf.appendSlice("null");
        }
        try buf.print(",\"houses\":{d},\"mortgaged\":{},\"rent\":[", .{ lot.houses, lot.mortgaged });
        for (s.rent, 0..) |r, ri| {
            if (ri > 0) try buf.appendSlice(",");
            try buf.print("{d}", .{r});
        }
        try buf.appendSlice("]}");
    }
    try buf.appendSlice("]");

    try buf.appendSlice(",\"log\":[");
    for (g.log, 0..) |line, i| {
        if (i > 0) try buf.appendSlice(",");
        if (line.len == 0) {
            try buf.appendSlice("\"\"");
        } else {
            try appendJsonString(&buf, allocator, line.text());
        }
    }
    try buf.appendSlice("]}");

    return buf.toOwnedSlice();
}

fn appendJsonString(buf: *std.array_list.Managed(u8), allocator: std.mem.Allocator, s: []const u8) !void {
    const json = try std.json.Stringify.valueAlloc(allocator, s, .{});
    defer allocator.free(json);
    try buf.appendSlice(json);
}

const expect = std.testing.expect;

test "serialize state produces valid JSON" {
    const themes = rules.themes;
    var g = Game.init(&themes[0], &.{ .{ .name = "Ann" }, .{ .name = "Bot", .bot = true } }, 1);
    g.lots[1].owner = 0;
    g.lots[3].owner = 1;
    g.players[0].cash = 1200;

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const state = try serializeState(&g, arena.allocator());

    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, state, .{});
    defer parsed.deinit();

    try expect(parsed.value == .object);
    const obj = parsed.value.object;
    try expect(obj.get("phase") != null);
    try expect(obj.get("players") != null);
    try expect(obj.get("properties") != null);
}

test "serialize state includes player cash and property ownership" {
    const themes = rules.themes;
    var g = Game.init(&themes[0], &.{ .{ .name = "Ann" }, .{ .name = "Bot", .bot = true } }, 1);
    g.lots[1].owner = 0;
    g.players[0].cash = 1200;

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const state = try serializeState(&g, arena.allocator());

    try expect(std.mem.indexOf(u8, state, "\"cash\":1200") != null);
    try expect(std.mem.indexOf(u8, state, "\"owner\":\"Ann\"") != null);
}
