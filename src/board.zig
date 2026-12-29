pub const Kind = enum { start, street, station, utility, tax, surprise, fund, jail, park, go_to_jail };

pub const station_group = 8;
pub const utility_group = 9;

pub const Square = struct {
    kind: Kind,
    /// Position in the theme's name list for this kind.
    index: u8 = 0,
    /// 0-7 are the street colours.
    group: u8 = 0,
    /// Purchase price, or the amount due on a tax square.
    price: i32 = 0,
    house_cost: i32 = 0,
    /// Rent with 0-4 houses, then a hotel.
    rent: [6]i32 = @splat(0),

    pub fn ownable(s: Square) bool {
        return s.kind == .street or s.kind == .station or s.kind == .utility;
    }
};

fn street(index: u8, group: u8, price: i32, rent: [6]i32) Square {
    return .{
        .kind = .street,
        .index = index,
        .group = group,
        .price = price,
        .house_cost = 50 * (@as(i32, group / 2) + 1),
        .rent = rent,
    };
}

fn station(index: u8) Square {
    return .{ .kind = .station, .index = index, .group = station_group, .price = 200 };
}

fn utility(index: u8) Square {
    return .{ .kind = .utility, .index = index, .group = utility_group, .price = 150 };
}

pub const jail = 10;

pub const squares = [40]Square{
    .{ .kind = .start },
    street(0, 0, 60, .{ 2, 10, 30, 90, 160, 250 }),
    .{ .kind = .fund },
    street(1, 0, 60, .{ 4, 20, 60, 180, 320, 450 }),
    .{ .kind = .tax, .price = 200 },
    station(0),
    street(2, 1, 100, .{ 6, 30, 90, 270, 400, 550 }),
    .{ .kind = .surprise },
    street(3, 1, 100, .{ 6, 30, 90, 270, 400, 550 }),
    street(4, 1, 120, .{ 8, 40, 100, 300, 450, 600 }),
    .{ .kind = .jail },
    street(5, 2, 140, .{ 10, 50, 150, 450, 625, 750 }),
    utility(0),
    street(6, 2, 140, .{ 10, 50, 150, 450, 625, 750 }),
    street(7, 2, 160, .{ 12, 60, 180, 500, 700, 900 }),
    station(1),
    street(8, 3, 180, .{ 14, 70, 200, 550, 750, 950 }),
    .{ .kind = .fund },
    street(9, 3, 180, .{ 14, 70, 200, 550, 750, 950 }),
    street(10, 3, 200, .{ 16, 80, 220, 600, 800, 1000 }),
    .{ .kind = .park },
    street(11, 4, 220, .{ 18, 90, 250, 700, 875, 1050 }),
    .{ .kind = .surprise },
    street(12, 4, 220, .{ 18, 90, 250, 700, 875, 1050 }),
    street(13, 4, 240, .{ 20, 100, 300, 750, 925, 1100 }),
    station(2),
    street(14, 5, 260, .{ 22, 110, 330, 800, 975, 1150 }),
    street(15, 5, 260, .{ 22, 110, 330, 800, 975, 1150 }),
    utility(1),
    street(16, 5, 280, .{ 24, 120, 360, 850, 1025, 1200 }),
    .{ .kind = .go_to_jail },
    street(17, 6, 300, .{ 26, 130, 390, 900, 1100, 1275 }),
    street(18, 6, 300, .{ 26, 130, 390, 900, 1100, 1275 }),
    .{ .kind = .fund },
    street(19, 6, 320, .{ 28, 150, 450, 1000, 1200, 1400 }),
    station(3),
    .{ .kind = .surprise },
    street(20, 7, 350, .{ 35, 175, 500, 1100, 1300, 1500 }),
    .{ .kind = .tax, .price = 100 },
    street(21, 7, 400, .{ 50, 200, 600, 1400, 1700, 2000 }),
};

pub const Card = struct {
    /// Unused for `go_to`, whose text comes from the themed square name.
    text: []const u8 = "",
    effect: union(enum) {
        go_to: u8,
        nearest: Kind,
        back: u8,
        cash: i32,
        /// Cost per house, then per hotel.
        repairs: [2]i32,
        jail,
        jail_card,
    },
};

pub const surprise = [16]Card{
    .{ .effect = .{ .go_to = 0 } },
    .{ .effect = .{ .go_to = 24 } },
    .{ .effect = .{ .go_to = 11 } },
    .{ .effect = .{ .go_to = 5 } },
    .{ .effect = .{ .go_to = 39 } },
    .{ .text = "Take the next train. Any rent is doubled", .effect = .{ .nearest = .station } },
    .{ .text = "Take the next train. Any rent is doubled", .effect = .{ .nearest = .station } },
    .{ .text = "Inspect the next utility. Any rent is 10x the dice", .effect = .{ .nearest = .utility } },
    .{ .text = "Your phone app hits the top ten", .effect = .{ .cash = 50 } },
    .{ .text = "A lawyer owes you a favour. Keep this card to leave jail", .effect = .jail_card },
    .{ .text = "You took a wrong turn. Go back 3 squares", .effect = .{ .back = 3 } },
    .{ .text = "You are caught without a ticket. Off to jail", .effect = .jail },
    .{ .text = "Your buildings need repairs", .effect = .{ .repairs = .{ 25, 100 } } },
    .{ .text = "You parked on the pavement", .effect = .{ .cash = -15 } },
    .{ .text = "A film crew rents your roof", .effect = .{ .cash = 150 } },
    .{ .text = "You dropped your phone in the river", .effect = .{ .cash = -50 } },
};

pub const fund = [16]Card{
    .{ .effect = .{ .go_to = 0 } },
    .{ .text = "The bank refunds years of hidden fees", .effect = .{ .cash = 200 } },
    .{ .text = "You crack a tooth on street food", .effect = .{ .cash = -50 } },
    .{ .text = "You sell old furniture", .effect = .{ .cash = 50 } },
    .{ .text = "A lawyer owes you a favour. Keep this card to leave jail", .effect = .jail_card },
    .{ .text = "You are caught without a ticket. Off to jail", .effect = .jail },
    .{ .text = "You let your flat for the summer", .effect = .{ .cash = 100 } },
    .{ .text = "Your old bike sells online", .effect = .{ .cash = 20 } },
    .{ .text = "Your old song is used in an advert", .effect = .{ .cash = 100 } },
    .{ .text = "A pipe bursts in your kitchen", .effect = .{ .cash = -100 } },
    .{ .text = "Language course fees", .effect = .{ .cash = -50 } },
    .{ .text = "You fix a neighbour's laptop", .effect = .{ .cash = 25 } },
    .{ .text = "A storm damages your roofs", .effect = .{ .repairs = .{ 40, 115 } } },
    .{ .text = "You win the office karaoke night", .effect = .{ .cash = 10 } },
    .{ .text = "You sell a painting from your attic", .effect = .{ .cash = 100 } },
    .{ .text = "You find cash in an old coat", .effect = .{ .cash = 10 } },
};
