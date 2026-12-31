//! Computer players: the moves they may make now, and the question that lets a decision model pick one.

const std = @import("std");
const board = @import("board.zig");
const game = @import("game.zig");
const Game = game.Game;
const Trade = game.Trade;
const squares = board.squares;

/// Tev1 is trained on questions with at most this many options.
pub const max_actions = 24;
/// Enough for the longest request body.
pub const max_request = 16 * 1024;

pub const Action = union(enum) {
    roll,
    use_jail_card,
    pay_fine,
    buy,
    decline,
    end_turn,
    bankrupt,
    accept,
    refuse,
    pass,
    bid: i32,
    /// Decide on the most to pay in the auction.
    limit: i32,
    build: u8,
    redeem: u8,
    sell: u8,
    mortgage: u8,
    offer: Trade,
};

/// The seat that has to act: whoever was offered a trade or may bid, otherwise the current player.
pub fn decider(g: *const Game) u8 {
    if (g.offer) |t| return t.to;
    return if (g.phase == .auction) g.auction.bidder else g.current;
}

/// The legal moves for `decider`. A single move needs no decision. Empty once the game is over.
pub fn actions(g: *Game, buf: *[max_actions]Action) []const Action {
    var list: std.ArrayList(Action) = .initBuffer(buf);
    if (g.phase == .over) return list.items;
    if (g.offer != null) {
        list.appendSliceAssumeCapacity(&.{ .accept, .refuse });
        return list.items;
    }
    if (g.me().cash < 0) {
        if (g.canGoBankrupt()) list.appendAssumeCapacity(.bankrupt) else for (0..40) |i| {
            const sq: u8 = @intCast(i);
            // A full list is fine: the player is asked again until the debt is paid.
            if (g.canSell(sq)) list.appendBounded(.{ .sell = sq }) catch break;
            if (g.canMortgage(sq)) list.appendBounded(.{ .mortgage = sq }) catch break;
        }
        return list.items;
    }
    switch (g.phase) {
        .roll => {
            if (g.canUseJailCard()) list.appendAssumeCapacity(.use_jail_card);
            if (g.canPayFine()) list.appendAssumeCapacity(.pay_fine);
            list.appendAssumeCapacity(.roll);
        },
        .buy => {
            if (g.canBuy()) list.appendAssumeCapacity(.buy);
            list.appendAssumeCapacity(.decline);
        },
        .auction => {
            const a = g.auction;
            if (a.limits[a.bidder]) |most| {
                // A few large steps, so an auction between computer players does not take long.
                const raise = @max(game.min_raise, @divTrunc(most, 50) * 10);
                const amount = @min(most, a.bid + raise);
                list.appendAssumeCapacity(if (g.canBid(amount)) .{ .bid = amount } else .pass);
                return list.items;
            }
            list.appendAssumeCapacity(.pass);
            var last: i32 = 0;
            // Half the list price or all of it. Given higher options, the models pay too much.
            for (1..3) |halves| {
                const amount = @min(g.players[a.bidder].cash, @divExact(squares[g.me().pos].price, 2) * @as(i32, @intCast(halves)));
                if (amount == last or !g.canBid(amount)) continue;
                list.appendAssumeCapacity(.{ .limit = amount });
                last = amount;
            }
        },
        .done => {
            // First, because d1:3b tends to choose the last option.
            list.appendAssumeCapacity(.end_turn);
            for (0..40) |i| {
                const sq: u8 = @intCast(i);
                if (g.canBuild(sq)) list.appendBounded(.{ .build = sq }) catch break;
                if (g.canRedeem(sq)) list.appendBounded(.{ .redeem = sq }) catch break;
                if (g.may_offer) if (g.fairOffer(sq)) |t| list.appendBounded(.{ .offer = t }) catch break;
            }
        },
        .over => unreachable,
    }
    return list.items;
}

pub fn apply(g: *Game, action: Action) void {
    switch (action) {
        .roll => g.roll(),
        .use_jail_card => g.useJailCard(),
        .pay_fine => g.payFine(),
        .buy => g.buy(),
        .decline => g.decline(),
        .end_turn => g.endTurn(),
        .bankrupt => g.goBankrupt(),
        .accept => g.answerOffer(true),
        .refuse => g.answerOffer(false),
        .pass => g.pass(),
        .bid => |amount| g.bid(amount),
        .limit => |amount| g.auction.limits[g.auction.bidder] = amount,
        .build => |sq| g.build(sq),
        .redeem => |sq| g.redeem(sq),
        .sell => |sq| g.sell(sq),
        .mortgage => |sq| g.mortgage(sq),
        .offer => |t| {
            g.may_offer = false;
            g.offer = t;
        },
    }
}

/// The System One request body asking `model` to pick from `options`. The answer is the key of an option.
pub fn writeRequest(g: *Game, options: []const Action, model: []const u8, w: *std.Io.Writer) !void {
    var buf: [4096]u8 = undefined;
    var json: std.json.Stringify = .{ .writer = w };
    try json.beginObject();
    try json.objectField("model");
    try json.write(model);
    try json.objectField("state");
    var state: std.Io.Writer = .fixed(&buf);
    try writeState(g, &state);
    try json.write(state.buffered());
    try json.objectField("questions");
    try json.beginObject();
    try json.objectField("move");
    try json.beginObject();
    try json.objectField("type");
    try json.write("choice");
    try json.objectField("instructions");
    try json.write(instructions(g));
    try json.objectField("criteria");
    try json.beginObject();
    for (options, 0..) |action, i| {
        var key: [key_len]u8 = undefined;
        try json.objectField(actionKey(action, i, &key));
        var text: std.Io.Writer = .fixed(&buf);
        try describe(g, action, &text);
        try json.write(text.buffered());
    }
    try json.endObject();
    try json.endObject();
    try json.endObject();
    try json.endObject();
}

const key_len = 24;

fn actionKey(action: Action, i: usize, buf: *[key_len]u8) []const u8 {
    return std.fmt.bufPrint(buf, "{s}_{d}", .{ @tagName(action), i }) catch unreachable;
}

/// Finds the option a model named, or null when it made one up.
pub fn findAction(options: []const Action, answer: []const u8) ?Action {
    for (options, 0..) |action, i| {
        var key: [key_len]u8 = undefined;
        if (std.mem.eql(u8, answer, actionKey(action, i, &key))) return action;
    }
    return null;
}

fn instructions(g: *Game) []const u8 {
    if (g.offer != null) return "Another player proposes a trade. Should you accept it? Accept only when what you get is worth at least what you give.";
    if (g.me().cash < 0) return "You must raise cash. Which move gives up the least rent for the cash it raises?";
    return switch (g.phase) {
        .buy => "You landed on a property nobody owns. Which move gives you the best chance to win the game?",
        .auction => "A property is up for auction. What is the most you should bid to have the best chance to win the game?",
        .roll => "You are in jail. Which move gives you the best chance to win the game?",
        else => "It is the end of your turn. Which move gives you the best chance to win the game?",
    };
}

const group_names = [_][]const u8{ "brown", "light blue", "pink", "orange", "red", "yellow", "green", "dark blue", "station", "utility" };

fn writeState(g: *Game, w: *std.Io.Writer) !void {
    const seat = decider(g);
    try w.writeAll(
        \\A property trading board game. The last player who is not bankrupt wins.
        \\Rent from your properties wins the game. Owning every property of a colour doubles its rent and lets you build houses, which raise it much further.
        \\Cash earns nothing, but a player who cannot pay a rent has to sell houses at half price or mortgage properties.
        \\
    );
    try w.print("You have {d} cash. The highest rent on the board you can owe is about {d}, before cards.\n", .{ g.players[seat].cash, highestRent(g, seat) });
    try writeHoldings(g, seat, "You own", w);
    for (g.players[0..g.count], 0..) |p, i| {
        if (i == seat or p.bankrupt) continue;
        try w.print("Player {d} has {d} cash.\n", .{ i + 1, p.cash });
        try writeHoldings(g, @intCast(i), "This player owns", w);
    }
    if (g.phase == .auction) {
        const sq = g.me().pos;
        try w.print("{s} ({s}, list price {d}) is up for auction.", .{ g.squareName(sq), group_names[squares[sq].group], squares[sq].price });
        try writeGain(g, sq, seat, w);
    }
}

/// What owning a property nobody has yet would do for a player.
fn writeGain(g: *const Game, sq: u8, seat: u8, w: *std.Io.Writer) !void {
    const s = squares[sq];
    var after = g.*;
    after.lots[sq].owner = seat;
    try w.print(" It earns {d} rent", .{typicalRent(&after, sq)});
    if (s.kind == .street) try w.print(", or {d} with a hotel", .{s.rent[game.hotel]});
    try w.writeAll(".");
    if (g.phase == .buy) try w.print(" You keep {d} cash.", .{after.players[seat].cash - s.price});
    try writeGroupEffect(&after, seat, s.group, w);
    for (0..g.count) |i| {
        if (i != seat and g.groupCount(@intCast(i), s.group) == groupSize(s.group) - 1)
            try w.print(" It stops player {d} from owning every {s} property.", .{ i + 1, group_names[s.group] });
    }
}

fn writeHoldings(g: *Game, seat: u8, intro: []const u8, w: *std.Io.Writer) !void {
    try w.print("{s}: ", .{intro});
    var any = false;
    for (group_names, 0..) |name, group| {
        const held = g.groupCount(seat, @intCast(group));
        if (held == 0) continue;
        try w.print("{s}{d} of {d} {s}", .{ if (any) ", " else "", held, groupSize(@intCast(group)), name });
        var houses: u32 = 0;
        for (g.lots, squares) |lot, s| if (s.ownable() and s.group == group) {
            houses += lot.houses;
        };
        if (houses > 0) try w.print(" with {d} houses", .{houses});
        any = true;
    }
    try w.writeAll(if (any) ".\n" else "nothing.\n");
}

fn groupSize(group: u8) u8 {
    var n: u8 = 0;
    for (squares) |s| n += @intFromBool(s.ownable() and s.group == group);
    return n;
}

fn highestRent(g: *const Game, seat: u8) i32 {
    var most: i32 = 0;
    for (g.lots, 0..) |lot, sq| {
        const owner = lot.owner orelse continue;
        if (owner != seat and !lot.mortgaged) most = @max(most, typicalRent(g, @intCast(sq)));
    }
    return most;
}

/// The rent now, with an average roll for utilities.
fn typicalRent(g: *const Game, sq: u8) i32 {
    var average = g.*;
    average.dice = .{ 3, 4 };
    return average.rent(sq, false);
}

fn describe(g: *Game, action: Action, w: *std.Io.Writer) !void {
    // Trying the move on a copy gives the cash and rents that follow from it.
    var after = g.*;
    switch (action) {
        .roll, .bankrupt => {},
        else => apply(&after, action),
    }
    const cash = after.players[decider(g)].cash;
    switch (action) {
        .roll => if (g.me().jail_turn == 3) {
            try w.print("Roll a last time. Without a double you pay {d} and leave jail anyway.", .{game.jail_fine});
        } else try w.writeAll("Stay in jail unless you roll a double. You keep collecting rent and owe none while you wait."),
        .use_jail_card => try w.writeAll("Use your free card to leave jail and move this turn."),
        .pay_fine => try w.print("Pay {d} to leave jail and move this turn. You keep {d} cash.", .{ game.jail_fine, cash }),
        .buy => {
            const sq = g.me().pos;
            const s = squares[sq];
            try w.print("Buy {s} ({s}) for {d}.", .{ g.squareName(sq), group_names[s.group], s.price });
            try writeGain(g, sq, g.current, w);
        },
        // Told that it may bid too, d1:3b never buys.
        .decline => try w.print("Do not buy {s}. It is auctioned.", .{g.squareName(g.me().pos)}),
        .pass => try w.writeAll("Do not bid."),
        .bid => unreachable, // Follows from the limit without asking.
        .limit => |amount| try w.print("Bid up to {d}. You keep at least {d} cash.", .{ amount, cash - amount }),
        .end_turn => try w.print("Do nothing more this turn. You keep {d} cash.", .{cash}),
        .build => |sq| try w.print("Build on {s} for {d}. Its rent rises from {d} to {d}. You keep {d} cash.", .{
            g.squareName(sq), squares[sq].house_cost, typicalRent(g, sq), typicalRent(&after, sq), cash,
        }),
        .redeem => |sq| try w.print("Pay off the mortgage on {s} for {d}. It earns {d} rent again. You keep {d} cash.", .{
            g.squareName(sq), Game.redeemCost(sq), typicalRent(&after, sq), cash,
        }),
        .sell => |sq| try w.print("Raise {d} by selling a building on {s}. This gives up {d} rent.", .{
            @divExact(squares[sq].house_cost, 2), g.squareName(sq), typicalRent(g, sq) - typicalRent(&after, sq),
        }),
        .mortgage => |sq| try w.print("Raise {d} by mortgaging {s}. This gives up {d} rent.", .{
            @divExact(squares[sq].price, 2), g.squareName(sq), typicalRent(g, sq),
        }),
        .bankrupt => try w.writeAll("Declare bankruptcy."),
        .offer => |t| {
            const sq: u8 = @intCast(std.mem.indexOfScalar(bool, &t.lots, true).?);
            try w.print("Offer player {d} {d} cash for", .{ t.to + 1, t.cash });
            try writeLot(g, sq, w);
            try w.writeAll(".");
            after.answerOffer(true);
            try w.print(" You keep {d} cash.", .{after.me().cash});
            try writeGroupEffect(&after, g.current, squares[sq].group, w);
        },
        .accept => {
            const t = g.offer.?;
            for ([_]struct { []const u8, u8, i32 }{ .{ "You give", t.to, -t.cash }, .{ " You get", g.current, t.cash } }) |side| {
                const label, const from, const money = side;
                try w.print("{s}:", .{label});
                var any = false;
                for (t.lots, 0..) |selected, i| if (selected and g.lots[i].owner == from) {
                    if (any) try w.writeAll(",");
                    try writeLot(g, @intCast(i), w);
                    any = true;
                };
                if (money > 0) try w.print("{s} {d} cash", .{ if (any) "," else "", money });
                try w.writeAll(if (any or money > 0) "." else " nothing.");
            }
            for (group_names, 0..) |name, group| {
                if (completes(g, &after, t.to, @intCast(group))) try w.print(" You then own every {s} property.", .{name});
            }
        },
        .refuse => {
            try w.writeAll("Refuse the trade. Nothing changes hands.");
            // Written as a gain of refusing, because models read a warning under accept as a reason to accept.
            var accepted = g.*;
            accepted.answerOffer(true);
            for (group_names, 0..) |name, group| {
                if (completes(g, &accepted, g.current, @intCast(group))) try w.print(" It stops player {d} from owning every {s} property.", .{ g.current + 1, name });
            }
        },
    }
}

fn completes(before: *const Game, after: *const Game, seat: u8, group: u8) bool {
    return after.groupCount(seat, group) == groupSize(group) and before.groupCount(seat, group) < groupSize(group);
}

fn writeLot(g: *const Game, sq: u8, w: *std.Io.Writer) !void {
    try w.print(" {s} ({s}, list price {d}", .{ g.squareName(sq), group_names[squares[sq].group], squares[sq].price });
    if (g.lots[sq].mortgaged) try w.print(", mortgaged, {d} to pay off", .{Game.redeemCost(sq)});
    try w.writeAll(")");
}

fn writeGroupEffect(after: *const Game, seat: u8, group: u8, w: *std.Io.Writer) !void {
    const held = after.groupCount(seat, group);
    const size = groupSize(group);
    if (held == size) {
        try w.print(" You then own every {s} property.", .{group_names[group]});
    } else try w.print(" You then own {d} of {d} {s} properties.", .{ held, size, group_names[group] });
}

const themes = @import("themes.zig").all;
const expect = std.testing.expect;

test "random legal moves never break the rules, and sampled questions fit and map back to their moves" {
    var finished: usize = 0;
    for (0..100) |seed| {
        const count = 2 + seed % 5;
        const seats: [game.max_players]game.Seat = @splat(.{ .name = "Bot", .bot = true });
        var g: Game = .init(&themes[seed % themes.len], seats[0..count], seed);
        var prng: std.Random.DefaultPrng = .init(seed);
        for (0..20_000) |step| {
            var buf: [max_actions]Action = undefined;
            const options = actions(&g, &buf);
            if (options.len == 0) break;
            if (options.len > 1 and step % 16 == 0) {
                var body: [max_request]u8 = undefined;
                var w: std.Io.Writer = .fixed(&body);
                try writeRequest(&g, options, "m", &w);
                const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, w.buffered(), .{});
                defer parsed.deinit();
                const keys = parsed.value.object.get("questions").?.object.get("move").?.object.get("criteria").?.object.keys();
                try std.testing.expectEqual(options.len, keys.len);
                for (keys, options) |key, option| try std.testing.expectEqual(option, findAction(options, key).?);
            }
            apply(&g, options[prng.random().uintLessThan(usize, options.len)]);
            for (g.players[0..count], 0..) |p, i| {
                if (i != g.current) try expect(p.cash >= 0);
                for (g.lots) |lot| if (lot.owner == @as(u8, @intCast(i))) try expect(!p.bankrupt);
            }
            for (g.lots) |lot| try expect(!lot.mortgaged or lot.houses == 0);
        }
        finished += @intFromBool(g.phase == .over);
    }
    try expect(finished > 0);
    try std.testing.expectEqual(null, findAction(&.{.roll}, "buy_0"));
}

fn description(g: *Game, action: Action, buf: []u8) ![]const u8 {
    var w: std.Io.Writer = .fixed(buf);
    try describe(g, action, &w);
    return w.buffered();
}

test "a trade question tells what changes hands, including mortgages and complete colours" {
    var buf: [512]u8 = undefined;
    var g: Game = .init(&themes[0], &.{ .{ .name = "Ann" }, .{ .name = "Bot", .bot = true } }, 1);
    g.lots[1] = .{ .owner = 0, .mortgaged = true };
    g.lots[3].owner = 1;
    g.lots[39].owner = 0;
    var t: Trade = .{ .to = 1, .cash = -50 };
    t.lots[1] = true;
    t.lots[3] = true;
    t.lots[39] = true;
    g.offer = t;
    try expect(decider(&g) == 1);
    var expected: [512]u8 = undefined;
    try std.testing.expectEqualStrings(
        try std.fmt.bufPrint(&expected, "You give: {s} (brown, list price 60), 50 cash. You get: {s} (brown, list price 60, mortgaged, 33 to pay off), {s} (dark blue, list price 400).", .{
            g.squareName(3), g.squareName(1), g.squareName(39),
        }),
        try description(&g, .accept, &buf),
    );
    t.lots[3] = false;
    g.offer = t;
    try expect(std.mem.endsWith(u8, try description(&g, .accept, &buf), " You then own every brown property."));
}

test "a computer player bids up to its limit and no further" {
    var buf: [max_actions]Action = undefined;
    var g: Game = .init(&themes[0], &.{ .{ .name = "Ann" }, .{ .name = "Bot", .bot = true } }, 1);
    g.me().pos = 39;
    g.phase = .buy;
    g.decline();
    try expect(actions(&g, &buf).len == 3);
    apply(&g, .{ .limit = 200 });
    try std.testing.expectEqualSlices(Action, &.{.{ .bid = 40 }}, actions(&g, &buf));
    apply(&g, .{ .bid = 40 });
    g.bid(185);
    try std.testing.expectEqualSlices(Action, &.{.{ .bid = 200 }}, actions(&g, &buf));
    apply(&g, .{ .bid = 200 });
    g.bid(210);
    try std.testing.expectEqualSlices(Action, &.{.pass}, actions(&g, &buf));
}

test "the last roll in jail is not described as a free stay" {
    var buf: [512]u8 = undefined;
    var g: Game = .init(&themes[0], &.{ .{ .name = "Ann" }, .{ .name = "Bo" } }, 1);
    g.players[0].jail_turn = 2;
    try expect(std.mem.startsWith(u8, try description(&g, .roll, &buf), "Stay in jail"));
    g.players[0].jail_turn = 3;
    try std.testing.expectEqualStrings("Roll a last time. Without a double you pay 50 and leave jail anyway.", try description(&g, .roll, &buf));
}
