const std = @import("std");
const assert = std.debug.assert;
const board = @import("board.zig");
const Theme = @import("themes.zig").Theme;

const squares = board.squares;

pub const max_players = 6;
pub const hotel = 5;
pub const jail_fine = 50;
pub const salary = 200;

pub const Seat = struct {
    name: []const u8,
    bot: bool = false,
};

pub const Player = struct {
    name: []const u8 = "",
    bot: bool = false,
    cash: i32 = 1500,
    pos: u8 = 0,
    /// 0 when free, otherwise which attempt at rolling a double comes next (1-3).
    jail_turn: u8 = 0,
    jail_cards: u8 = 0,
    bankrupt: bool = false,
};

pub const Lot = struct {
    owner: ?u8 = null,
    /// `hotel` means the four houses were replaced by a hotel.
    houses: u8 = 0,
    mortgaged: bool = false,
};

pub const Phase = enum { roll, buy, auction, done, over };

pub const min_raise = 10;

/// Players bid in turn. Whoever passes is out, and the last one left pays their bid.
pub const Auction = struct {
    bidder: u8,
    /// The highest bid so far, made by `leader`.
    bid: i32 = 0,
    leader: ?u8 = null,
    passed: [max_players]bool = @splat(false),
    /// The most each computer player wants to pay, once it has decided.
    limits: [max_players]?i32 = @splat(null),
};

pub const Trade = struct {
    to: u8,
    /// Every selected lot changes hands between the current player and `to`.
    lots: [40]bool = @splat(false),
    /// Paid by the current player; negative means `to` pays.
    cash: i32 = 0,
};

pub const Line = struct {
    buf: [160]u8 = undefined,
    len: usize = 0,
    cash_change: i32 = 0,
    move_count: usize = 0,

    pub fn text(l: *const Line) []const u8 {
        return l.buf[0..l.len];
    }
};

const Move = struct {
    square: u8,
    kind: enum { forward, backward, jump },
};

const Deck = struct {
    order: [16]u8 = std.simd.iota(u8, 16),
    next: u8 = 0,

    fn draw(d: *Deck, cards: *const [16]board.Card) board.Card {
        defer d.next = (d.next + 1) % 16;
        return cards[d.order[d.next]];
    }
};

pub const Game = struct {
    theme: *const Theme,
    players: [max_players]Player = @splat(.{}),
    count: u8,
    current: u8 = 0,
    turn_opening_cash: i32 = 0,
    phase: Phase = .roll,
    /// For the property the current player is on. Only used in the auction phase.
    auction: Auction = .{ .bidder = 0 },
    lots: [40]Lot = @splat(.{}),
    dice: [2]u8 = .{ 1, 1 },
    doubles: u8 = 0,
    /// Who gets the current player's assets if they go bankrupt; null is the bank.
    creditor: ?u8 = null,
    /// A proposal from the current player, waiting for an answer from `offer.to`.
    offer: ?Trade = null,
    /// Whether a computer player may propose a trade this turn. Not every turn, so humans are not asked constantly.
    may_offer: bool = false,
    surprise: Deck = .{},
    fund: Deck = .{},
    prng: std.Random.DefaultPrng,
    /// Oldest line first.
    log: [12]Line = @splat(.{}),
    log_revision: usize = 0,
    moves: [4]Move = undefined,
    move_count: usize = 0,

    pub fn init(theme: *const Theme, seats: []const Seat, seed: u64) Game {
        assert(seats.len >= 2 and seats.len <= max_players);
        var g: Game = .{ .theme = theme, .count = @intCast(seats.len), .prng = .init(seed) };
        for (seats, 0..) |seat, i| g.players[i] = .{ .name = seat.name, .bot = seat.bot };
        g.prng.random().shuffle(u8, &g.surprise.order);
        g.prng.random().shuffle(u8, &g.fund.order);
        g.turn_opening_cash = g.me().cash;
        return g;
    }

    pub fn me(g: *Game) *Player {
        return &g.players[g.current];
    }

    pub fn squareName(g: *const Game, sq: u8) []const u8 {
        const s = squares[sq];
        return switch (s.kind) {
            .start => "Start",
            .street => g.theme.streets[s.index],
            .station => g.theme.stations[s.index],
            .utility => g.theme.utilities[s.index],
            .tax => if (sq == 4) "Income Tax" else "Luxury Tax",
            .surprise => "Surprise",
            .fund => "City Fund",
            .jail => "Jail",
            .park => "City Park",
            .go_to_jail => "Go To Jail",
        };
    }

    pub fn turnCashChange(g: *const Game) i32 {
        return g.players[g.current].cash - g.turn_opening_cash;
    }

    fn say(g: *Game, comptime fmt: []const u8, args: anytype) void {
        g.sayCash(0, fmt, args);
    }

    fn sayCash(g: *Game, change: i32, comptime fmt: []const u8, args: anytype) void {
        std.mem.copyForwards(Line, g.log[0 .. g.log.len - 1], g.log[1..]);
        const line = &g.log[g.log.len - 1];
        line.len = (std.fmt.bufPrint(&line.buf, fmt, args) catch unreachable).len;
        line.cash_change = change;
        line.move_count = g.move_count;
        g.log_revision += 1;
    }

    /// Recent events after a revision from this game. Cash changes are from the acting player's perspective.
    pub fn activitySince(g: *const Game, revision: usize) []const Line {
        const count = @min(g.log_revision -| revision, g.log.len);
        return g.log[g.log.len - count ..];
    }

    // Turn flow

    pub fn canRoll(g: *Game) bool {
        return g.phase == .roll and g.me().cash >= 0;
    }

    pub fn roll(g: *Game) void {
        const random = g.prng.random();
        g.play(random.intRangeAtMost(u8, 1, 6), random.intRangeAtMost(u8, 1, 6));
    }

    fn play(g: *Game, a: u8, b: u8) void {
        assert(g.canRoll());
        g.move_count = 0;
        g.dice = .{ a, b };
        const p = g.me();
        if (p.jail_turn > 0) {
            g.doubles = 0;
            if (a == b) {
                g.say("{s} rolls double {d} and leaves jail", .{ p.name, a });
            } else if (p.jail_turn < 3) {
                g.say("{s} rolls {d} and {d} and stays in jail", .{ p.name, a, b });
                p.jail_turn += 1;
                g.phase = .done;
                return;
            } else {
                g.sayCash(-jail_fine, "{s} pays a jail fine", .{p.name});
                g.pay(jail_fine, null);
            }
            p.jail_turn = 0;
            // Moving on could add a second creditor, so an unpaid fine ends the move here.
            if (p.cash < 0) {
                g.phase = .done;
                return;
            }
        } else if (a == b) {
            g.doubles += 1;
            if (g.doubles == 3) {
                g.say("{s} rolls a third double", .{p.name});
                g.goToJail();
                return;
            }
        } else g.doubles = 0;
        g.moveTo((p.pos + a + b) % 40);
        g.say("{s} rolls {d} and lands on {s}", .{ p.name, a + b, g.squareName(p.pos) });
        g.land(false);
    }

    fn moveTo(g: *Game, sq: u8) void {
        const p = g.me();
        if (sq < p.pos) {
            g.recordMove(.{ .square = 0, .kind = .forward });
            p.cash += salary;
            g.sayCash(salary, "{s} collects salary at Start", .{p.name});
        }
        g.recordMove(.{ .square = sq, .kind = .forward });
    }

    fn recordMove(g: *Game, move: Move) void {
        if (g.me().pos == move.square) return;
        g.me().pos = move.square;
        g.moves[g.move_count] = move;
        g.move_count += 1;
    }

    fn goToJail(g: *Game) void {
        const p = g.me();
        g.recordMove(.{ .square = board.jail, .kind = .jump });
        p.jail_turn = 1;
        g.doubles = 0;
        g.phase = .done;
        g.say("{s} goes to jail", .{g.me().name});
    }

    fn settle(g: *Game) void {
        g.phase = if (g.doubles > 0) .roll else .done;
    }

    fn pay(g: *Game, amount: i32, to: ?u8) void {
        g.me().cash -= amount;
        if (to) |t| g.players[t].cash += amount;
        g.creditor = to;
    }

    /// `boosted` applies the higher rent demanded by "nearest station/utility" cards.
    fn land(g: *Game, boosted: bool) void {
        const sq = g.me().pos;
        const s = squares[sq];
        switch (s.kind) {
            .street, .station, .utility => {
                const owner = g.lots[sq].owner orelse {
                    g.phase = .buy;
                    return;
                };
                if (owner != g.current and !g.lots[sq].mortgaged) {
                    const due = g.rent(sq, boosted);
                    g.pay(due, owner);
                    g.sayCash(-due, "{s} pays rent to {s}", .{ g.me().name, g.players[owner].name });
                }
            },
            .tax => {
                g.pay(s.price, null);
                g.sayCash(-s.price, "{s} pays {s}", .{ g.me().name, g.squareName(sq) });
            },
            .surprise => return g.apply("Surprise", g.surprise.draw(&board.surprise)),
            .fund => return g.apply("City Fund", g.fund.draw(&board.fund)),
            .go_to_jail => return g.goToJail(),
            .start, .jail, .park => {},
        }
        g.settle();
    }

    fn apply(g: *Game, deck: []const u8, card: board.Card) void {
        const p = g.me();
        switch (card.effect) {
            .go_to => |sq| {
                g.say("{s}: Advance to {s}", .{ deck, g.squareName(sq) });
                g.moveTo(sq);
                return g.land(false);
            },
            .nearest => |kind| {
                g.say("{s}: {s}", .{ deck, card.text });
                var sq = p.pos;
                while (squares[sq].kind != kind) sq = (sq + 1) % 40;
                g.moveTo(sq);
                return g.land(true);
            },
            .back => |n| {
                g.say("{s}: {s}", .{ deck, card.text });
                g.recordMove(.{ .square = p.pos - n, .kind = .backward });
                return g.land(false);
            },
            .cash => |amount| {
                if (amount >= 0) p.cash += amount else g.pay(-amount, null);
                g.sayCash(amount, "{s}: {s}", .{ deck, card.text });
            },
            .repairs => |cost| {
                var due: i32 = 0;
                for (g.lots) |lot| if (lot.owner == g.current) {
                    due += if (lot.houses == hotel) cost[1] else cost[0] * lot.houses;
                };
                g.sayCash(-due, "{s}: {s}", .{ deck, card.text });
                g.pay(due, null);
            },
            .jail => {
                g.say("{s}: {s}", .{ deck, card.text });
                return g.goToJail();
            },
            .jail_card => {
                g.say("{s}: {s}", .{ deck, card.text });
                p.jail_cards += 1;
            },
        }
        g.settle();
    }

    pub fn canPayFine(g: *Game) bool {
        return g.phase == .roll and g.me().jail_turn > 0 and g.me().cash >= jail_fine;
    }

    pub fn payFine(g: *Game) void {
        assert(g.canPayFine());
        g.pay(jail_fine, null);
        g.me().jail_turn = 0;
        g.sayCash(-jail_fine, "{s} pays a jail fine", .{g.me().name});
    }

    pub fn canUseJailCard(g: *Game) bool {
        return g.phase == .roll and g.me().jail_turn > 0 and g.me().jail_cards > 0;
    }

    pub fn useJailCard(g: *Game) void {
        assert(g.canUseJailCard());
        g.me().jail_cards -= 1;
        g.me().jail_turn = 0;
        g.say("{s} uses a card to leave jail", .{g.me().name});
    }

    pub fn canBuy(g: *Game) bool {
        return g.phase == .buy and g.me().cash >= squares[g.me().pos].price;
    }

    pub fn buy(g: *Game) void {
        assert(g.canBuy());
        const sq = g.me().pos;
        g.pay(squares[sq].price, null);
        g.lots[sq].owner = g.current;
        g.sayCash(-squares[sq].price, "{s} buys {s}", .{ g.me().name, g.squareName(sq) });
        g.settle();
    }

    /// Puts the property up for auction. The player who declined may bid too, but goes last.
    pub fn decline(g: *Game) void {
        assert(g.phase == .buy);
        g.phase = .auction;
        g.auction = .{ .bidder = g.current };
        g.say("{s} goes to auction", .{g.squareName(g.me().pos)});
        g.nextBidder();
    }

    pub fn canBid(g: *const Game, amount: i32) bool {
        const a = g.auction;
        return g.phase == .auction and amount >= a.bid + min_raise and amount <= g.players[a.bidder].cash;
    }

    pub fn bid(g: *Game, amount: i32) void {
        assert(g.canBid(amount));
        g.auction.bid = amount;
        g.auction.leader = g.auction.bidder;
        g.nextBidder();
    }

    pub fn pass(g: *Game) void {
        assert(g.phase == .auction);
        g.auction.passed[g.auction.bidder] = true;
        g.nextBidder();
    }

    /// Moves on to the next player who can still raise the bid, or ends the auction.
    fn nextBidder(g: *Game) void {
        const a = &g.auction;
        for (0..g.count) |_| {
            a.bidder = (a.bidder + 1) % g.count;
            if (a.bidder == a.leader) break;
            if (!a.passed[a.bidder] and g.canBid(a.bid + min_raise)) return;
        }
        const sq = g.me().pos;
        if (a.leader) |winner| {
            g.players[winner].cash -= a.bid;
            g.lots[sq].owner = winner;
            g.sayCash(if (winner == g.current) -a.bid else 0, "{s} buys {s} at auction for {s}{d}", .{ g.players[winner].name, g.squareName(sq), g.theme.currency, a.bid });
        } else g.say("Nobody bids for {s}", .{g.squareName(sq)});
        g.settle();
    }

    pub fn canEndTurn(g: *Game) bool {
        return g.phase == .done and g.me().cash >= 0;
    }

    pub fn endTurn(g: *Game) void {
        assert(g.canEndTurn());
        g.nextPlayer();
    }

    fn nextPlayer(g: *Game) void {
        g.doubles = 0;
        g.move_count = 0;
        g.phase = .roll;
        g.current = (g.current + 1) % g.count;
        while (g.me().bankrupt) g.current = (g.current + 1) % g.count;
        g.may_offer = g.prng.random().uintLessThan(u8, 4) == 0;
        g.turn_opening_cash = g.me().cash;
        g.log = @splat(.{});
    }

    /// Only allowed once selling and mortgaging everything would not clear the debt.
    pub fn canGoBankrupt(g: *Game) bool {
        if (g.phase == .over) return false;
        var total = g.me().cash;
        for (g.lots, squares) |lot, s| if (lot.owner == g.current) {
            total += @divExact(s.house_cost, 2) * lot.houses;
            if (!lot.mortgaged) total += @divExact(s.price, 2);
        };
        return total < 0;
    }

    pub fn goBankrupt(g: *Game) void {
        assert(g.canGoBankrupt());
        const p = g.me();
        for (&g.lots, squares) |*lot, s| if (lot.owner == g.current) {
            p.cash += @divExact(s.house_cost, 2) * lot.houses;
            lot.houses = 0;
            if (g.creditor) |c| lot.owner = c else lot.* = .{};
        };
        // The creditor was credited in full, so passing on the negative balance leaves what was really there.
        if (g.creditor) |c| {
            g.players[c].cash += p.cash;
            g.players[c].jail_cards += p.jail_cards;
        }
        p.* = .{ .name = p.name, .bot = p.bot, .cash = 0, .pos = p.pos, .bankrupt = true };
        g.nextPlayer();

        var alive: u8 = 0;
        for (g.players[0..g.count]) |q| alive += @intFromBool(!q.bankrupt);
        if (alive == 1) {
            g.phase = .over;
            g.say("{s} wins the game!", .{g.me().name});
        }
    }

    // Property

    pub fn groupCount(g: *const Game, player: u8, group: u8) u8 {
        var n: u8 = 0;
        for (g.lots, squares) |lot, s| n += @intFromBool(s.ownable() and s.group == group and lot.owner == player);
        return n;
    }

    fn ownsGroup(g: *const Game, player: u8, group: u8) bool {
        for (g.lots, squares) |lot, s| {
            if (s.ownable() and s.group == group and lot.owner != player) return false;
        }
        return true;
    }

    fn groupHasHouses(g: *const Game, group: u8) bool {
        for (g.lots, squares) |lot, s| {
            if (s.ownable() and s.group == group and lot.houses > 0) return true;
        }
        return false;
    }

    pub fn rent(g: *const Game, sq: u8, boosted: bool) i32 {
        const s = squares[sq];
        const owner = g.lots[sq].owner.?;
        if (s.kind == .street) {
            const houses = g.lots[sq].houses;
            return if (houses == 0 and g.ownsGroup(owner, s.group)) s.rent[0] * 2 else s.rent[houses];
        }
        if (s.kind == .utility) {
            const factor: i32 = if (boosted or g.ownsGroup(owner, s.group)) 10 else 4;
            return factor * (g.dice[0] + g.dice[1]);
        }
        const base: i32 = if (boosted) 50 else 25;
        return base << @intCast(g.groupCount(owner, s.group) - 1);
    }

    fn mine(g: *const Game, sq: u8) bool {
        return g.phase != .over and g.lots[sq].owner == g.current;
    }

    pub fn canBuild(g: *Game, sq: u8) bool {
        const s = squares[sq];
        const lot = g.lots[sq];
        if (!g.mine(sq) or s.kind != .street or lot.houses == hotel) return false;
        if (g.me().cash < s.house_cost or !g.ownsGroup(g.current, s.group)) return false;
        for (g.lots, squares) |other, o| {
            if (o.kind == .street and o.group == s.group and (other.mortgaged or other.houses < lot.houses)) return false;
        }
        return true;
    }

    pub fn build(g: *Game, sq: u8) void {
        assert(g.canBuild(sq));
        g.me().cash -= squares[sq].house_cost;
        g.lots[sq].houses += 1;
        const what = if (g.lots[sq].houses == hotel) "hotel" else "house";
        g.sayCash(-squares[sq].house_cost, "{s} builds a {s} on {s}", .{ g.me().name, what, g.squareName(sq) });
    }

    pub fn canSell(g: *Game, sq: u8) bool {
        const lot = g.lots[sq];
        if (!g.mine(sq) or lot.houses == 0) return false;
        for (g.lots, squares) |other, o| {
            if (o.kind == .street and o.group == squares[sq].group and other.houses > lot.houses) return false;
        }
        return true;
    }

    pub fn sell(g: *Game, sq: u8) void {
        assert(g.canSell(sq));
        g.me().cash += @divExact(squares[sq].house_cost, 2);
        g.lots[sq].houses -= 1;
        g.sayCash(@divExact(squares[sq].house_cost, 2), "{s} sells a building on {s}", .{ g.me().name, g.squareName(sq) });
    }

    pub fn canMortgage(g: *Game, sq: u8) bool {
        return g.mine(sq) and !g.lots[sq].mortgaged and !g.groupHasHouses(squares[sq].group);
    }

    pub fn mortgage(g: *Game, sq: u8) void {
        assert(g.canMortgage(sq));
        g.me().cash += @divExact(squares[sq].price, 2);
        g.lots[sq].mortgaged = true;
        g.sayCash(@divExact(squares[sq].price, 2), "{s} mortgages {s}", .{ g.me().name, g.squareName(sq) });
    }

    /// The mortgage value plus 10% interest.
    pub fn redeemCost(sq: u8) i32 {
        return @divTrunc(squares[sq].price * 11, 20);
    }

    pub fn canRedeem(g: *Game, sq: u8) bool {
        return g.mine(sq) and g.lots[sq].mortgaged and g.me().cash >= redeemCost(sq);
    }

    pub fn redeem(g: *Game, sq: u8) void {
        assert(g.canRedeem(sq));
        g.me().cash -= redeemCost(sq);
        g.lots[sq].mortgaged = false;
        g.sayCash(-redeemCost(sq), "{s} pays off the mortgage on {s}", .{ g.me().name, g.squareName(sq) });
    }

    // Trading

    pub fn tradable(g: *const Game, sq: u8, with: u8) bool {
        const owner = g.lots[sq].owner orelse return false;
        return (owner == g.current or owner == with) and !g.groupHasHouses(squares[sq].group);
    }

    pub fn canTrade(g: *Game, t: Trade) bool {
        if (g.phase == .over or t.to == g.current or t.to >= g.count or g.players[t.to].bankrupt) return false;
        if (t.cash > 0 and g.me().cash < t.cash) return false;
        if (t.cash < 0 and g.players[t.to].cash < -t.cash) return false;
        var any = false;
        for (t.lots, 0..) |selected, sq| if (selected) {
            if (!g.tradable(@intCast(sq), t.to)) return false;
            any = true;
        };
        return any;
    }

    pub fn trade(g: *Game, t: Trade) void {
        assert(g.canTrade(t));
        g.me().cash -= t.cash;
        g.players[t.to].cash += t.cash;
        for (&g.lots, t.lots) |*lot, selected| {
            if (selected) lot.owner = if (lot.owner == g.current) t.to else g.current;
        }
        if (t.cash == 0) {
            g.say("{s} and {s} make a trade", .{ g.me().name, g.players[t.to].name });
        } else {
            g.sayCash(-t.cash, "{s} {s} {s} in a trade", .{ g.me().name, if (t.cash > 0) "pays" else "receives cash from", g.players[t.to].name });
        }
    }

    fn worth(g: *const Game, player: u8) i32 {
        var total = g.players[player].cash;
        for (g.lots, squares) |lot, s| if (lot.owner == player) {
            const value = if (lot.mortgaged) @divExact(s.price, 2) else s.price;
            total += if (g.ownsGroup(player, s.group)) value * 2 else value;
            total += s.house_cost * lot.houses;
        };
        return total;
    }

    /// Whether a deal helps the other player at least as much as the current one, by list prices.
    pub fn isFair(g: *const Game, t: Trade) bool {
        var after = g.*;
        after.trade(t);
        const gain = after.worth(t.to) - g.worth(t.to);
        return gain >= 0 and gain >= after.worth(g.current) - g.worth(g.current);
    }

    /// The lowest fair price for a lot in a group the current player is collecting, if they can afford it.
    pub fn fairOffer(g: *Game, sq: u8) ?Trade {
        const group = squares[sq].group;
        const owner = g.lots[sq].owner orelse return null;
        const held = g.groupCount(g.current, group);
        if (owner == g.current or held == 0 or held < g.groupCount(owner, group)) return null;
        var t: Trade = .{ .to = owner };
        t.lots[sq] = true;
        while (g.me().cash - t.cash >= 100 and g.canTrade(t)) : (t.cash += 10) {
            if (g.isFair(t)) return t;
        }
        return null;
    }

    pub fn answerOffer(g: *Game, accept: bool) void {
        const t = g.offer.?;
        g.offer = null;
        if (accept) g.trade(t) else g.say("{s} declines the trade", .{g.players[t.to].name});
    }
};

const themes = @import("themes.zig").all;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

fn testGame() Game {
    return .init(&themes[0], &.{ .{ .name = "Ann" }, .{ .name = "Bo" }, .{ .name = "Cy" } }, 1);
}

test "income tax shows in the log and in the turn's cash change" {
    var g = testGame();
    g.play(2, 2);
    const line = g.log[g.log.len - 1];
    try std.testing.expectEqualStrings("Ann pays Income Tax", line.text());
    try expectEqual(-200, line.cash_change);
    try expectEqual(-200, g.turnCashChange());
    g.play(1, 4);
    try std.testing.expectEqualStrings("Ann pays Income Tax", g.log[g.log.len - 2].text());
    g.buy();
    g.endTurn();
    try expectEqual(0, g.turnCashChange());
    for (g.log) |entry| {
        try expectEqual(0, entry.len);
        try expectEqual(0, entry.cash_change);
    }
}

test "passing Start and landing on tax records both cash events" {
    var g = testGame();
    g.me().pos = 39;
    const before = g.log_revision;
    g.play(2, 3);
    const entries = g.activitySince(before);
    try expectEqual(3, entries.len);
    try expectEqual(200, entries[0].cash_change);
    try expectEqual(-200, entries[2].cash_change);
    try expectEqual(0, g.moves[entries[0].move_count - 1].square);
    try expectEqual(4, g.moves[entries[2].move_count - 1].square);
    try expectEqual(0, g.turnCashChange());
    try expectEqual(0, g.activitySince(g.log_revision).len);
}

test "advance and back cards record the actual direction" {
    var g = testGame();
    for (board.surprise, 0..) |card, i| {
        if (card.effect == .go_to and card.effect.go_to == 39) g.surprise.order[0] = @intCast(i);
        if (card.effect == .back) g.surprise.order[1] = @intCast(i);
    }
    g.play(1, 6);
    try expectEqual(2, g.move_count);
    try expectEqual(Move{ .square = 7, .kind = .forward }, g.moves[0]);
    try expectEqual(Move{ .square = 39, .kind = .forward }, g.moves[1]);
    g.buy();
    g.endTurn();
    g.me().pos = 34;
    g.play(1, 1);
    try expectEqual(36, g.moves[0].square);
    try expectEqual(Move{ .square = 33, .kind = .backward }, g.moves[1]);
}

test "buying, group rent and houses" {
    var g = testGame();
    g.play(1, 2);
    try expectEqual(.buy, g.phase);
    g.buy();
    try expectEqual(1440, g.players[0].cash);
    try expectEqual(4, g.rent(3, false));
    try expect(!g.canBuild(3));
    g.lots[1].owner = 0;
    try expectEqual(8, g.rent(3, false));
    g.build(3);
    try expect(!g.canBuild(3));
    try expect(!g.canMortgage(1));
    try expectEqual(20, g.rent(3, false));
    g.endTurn();
    g.play(1, 2);
    try expectEqual(1480, g.players[1].cash);
    try expectEqual(1410, g.players[0].cash);
}

test "the last bidder left in an auction pays their bid" {
    var g = testGame();
    g.players[2].cash = 45;
    g.play(1, 2);
    g.decline();
    try expectEqual(1, g.auction.bidder);
    try expect(!g.canBid(5));
    g.bid(40);
    // Cy cannot raise that, so Ann is next, although she declined the list price.
    try expectEqual(0, g.auction.bidder);
    try expect(!g.canBid(45) and !g.canBid(1501));
    g.bid(50);
    g.pass();
    try expectEqual(.done, g.phase);
    try expectEqual(0, g.lots[3].owner);
    try expectEqual(1450, g.players[0].cash);
    try expectEqual(1500, g.players[1].cash);
    try expectEqual(-50, g.log[g.log.len - 1].cash_change);
}

test "a property nobody bids for stays with the bank, and a double still gives another roll" {
    var g = testGame();
    g.me().pos = 1;
    g.play(1, 1);
    g.decline();
    for (0..3) |_| g.pass();
    try expectEqual(null, g.lots[3].owner);
    try expectEqual(.roll, g.phase);
    try expectEqual(0, g.current);
}

test "messages use the players' names" {
    var g = testGame();
    g.lots[3].owner = 1;
    g.play(1, 2);
    try std.testing.expectEqualStrings("Ann pays rent to Bo", g.log[g.log.len - 1].text());
    try expectEqual(-4, g.log[g.log.len - 1].cash_change);
}

test "station and utility rent" {
    var g = testGame();
    g.dice = .{ 3, 4 };
    g.lots[5].owner = 1;
    g.lots[12].owner = 1;
    try expectEqual(25, g.rent(5, false));
    try expectEqual(50, g.rent(5, true));
    try expectEqual(28, g.rent(12, false));
    try expectEqual(70, g.rent(12, true));
    for ([_]u8{ 15, 25, 35, 28 }) |sq| g.lots[sq].owner = 1;
    try expectEqual(200, g.rent(5, false));
    try expectEqual(70, g.rent(12, false));
}

test "doubles grant another roll and the third sends you to jail" {
    var g = testGame();
    g.players[0].pos = 10;
    g.play(5, 5);
    try expectEqual(.roll, g.phase);
    g.players[0].pos = 10;
    g.play(5, 5);
    g.play(1, 1);
    try expectEqual(board.jail, g.players[0].pos);
    try expectEqual(1, g.players[0].jail_turn);
    try expectEqual(.done, g.phase);
}

test "third failed jail roll costs the fine and moves" {
    var g = testGame();
    g.players[0].pos = board.jail;
    g.players[0].jail_turn = 1;
    for (0..2) |_| {
        g.play(4, 6);
        try expectEqual(board.jail, g.players[0].pos);
        g.phase = .roll;
    }
    g.play(4, 6);
    try expectEqual(20, g.players[0].pos);
    try expectEqual(1450, g.players[0].cash);
    try expectEqual(0, g.players[0].jail_turn);
}

test "passing Start pays the salary" {
    var g = testGame();
    g.players[0].pos = 35;
    g.play(2, 3);
    try expectEqual(1700, g.players[0].cash);
}

test "bankruptcy hands the creditor only what the debtor had" {
    var g = testGame();
    g.lots[39] = .{ .owner = 1 };
    g.lots[37] = .{ .owner = 1 };
    g.lots[1] = .{ .owner = 0, .mortgaged = true };
    g.players[0].pos = 36;
    g.players[0].cash = 40;
    g.play(1, 2);
    try expectEqual(-60, g.players[0].cash);
    try expect(!g.canEndTurn());
    g.goBankrupt();
    try expectEqual(1540, g.players[1].cash);
    try expectEqual(1, g.lots[1].owner);
    try expectEqual(1, g.current);
    try expectEqual(.roll, g.phase);
}

test "a fair trade pays for completing a group" {
    var g = testGame();
    g.lots[1].owner = 0;
    g.lots[3].owner = 1;
    var t: Trade = .{ .to = 1, .cash = 60 };
    t.lots[3] = true;
    try expect(!g.isFair(t));
    t.cash = 200;
    try expect(g.isFair(t));
    g.trade(t);
    try expectEqual(0, g.lots[3].owner);
    try expectEqual(1700, g.players[1].cash);
}

test "the offer for a missing lot is above its list price" {
    var g = testGame();
    g.lots[37].owner = 0;
    g.lots[39].owner = 1;
    g.offer = g.fairOffer(39);
    const cash = g.offer.?.cash;
    try expect(cash > squares[39].price);
    g.answerOffer(true);
    try expectEqual(0, g.lots[39].owner);
    try expectEqual(1500 + cash, g.players[1].cash);
    try expectEqual(null, g.offer);
}
