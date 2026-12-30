const std = @import("std");
const Icon = @import("icons.zig").Icon;

pub const Continent = enum { asia, europe, north_america };

/// How a country decorates its boards. Colours are 0xRRGGBBAA.
pub const Style = struct {
    pub const Pattern = enum(u8) { vietnam, finland, usa, taiwan, china, japan, thailand, sweden, germany, france, switzerland, czechia, ukraine, canada };

    continent: Continent,
    field: u32,
    ornament: u32,
    /// Position in assets/patterns.png.
    pattern: Pattern,
    icons: [4]Icon,
    pieces: *const PieceSet,
};

pub const PieceSet = struct {
    name: []const u8,
    icons: [12]Icon,
};

const chinese_zodiac: PieceSet = .{
    .name = "Chinese zodiac",
    .icons = .{ .rat, .ox, .tiger, .rabbit, .dragon_head, .snake, .horse_head, .goat, .monkey, .rooster, .dog, .pig },
};
const thai_zodiac: PieceSet = .{ .name = "Thai zodiac", .icons = chinese_zodiac.icons };
const vietnamese_zodiac: PieceSet = .{
    .name = "Vietnamese zodiac",
    .icons = .{ .rat, .buffalo, .tiger, .cat, .dragon_head, .snake, .horse_head, .goat, .monkey, .rooster, .dog, .pig },
};
const japanese_zodiac: PieceSet = .{
    .name = "Japanese zodiac",
    .icons = .{ .rat, .ox, .tiger, .rabbit, .dragon_head, .snake, .horse_head, .sheep, .monkey, .rooster, .dog, .boar },
};
const western_zodiac: PieceSet = .{
    .name = "Western zodiac",
    .icons = .{ .ram, .ox, .twins, .crab, .lion, .maiden, .scales, .scorpion, .bow, .goat, .water_jar, .fish },
};
const american_animals: PieceSet = .{
    .name = "North American animals",
    .icons = .{ .bison, .eagle, .bear, .raccoon, .turkey, .alligator, .beaver, .skunk, .wolf, .deer, .squirrel, .whale },
};

const styles = struct {
    const vietnam: Style = .{ .pieces = &vietnamese_zodiac, .pattern = .vietnam, .continent = .asia, .field = 0xB3201FFF, .ornament = 0xFFD34EFF, .icons = .{ .lotus, .scooter, .noodles, .buffalo } };
    const finland: Style = .{ .pieces = &western_zodiac, .pattern = .finland, .continent = .europe, .field = 0x1B4F9CFF, .ornament = 0xFFFFFFFF, .icons = .{ .moose, .sauna, .evergreen, .blueberries } };
    const usa: Style = .{ .pieces = &american_animals, .pattern = .usa, .continent = .north_america, .field = 0x1F2F5CFF, .ornament = 0xFFFFFFFF, .icons = .{ .liberty, .eagle, .coffee, .whale } };
    const canada: Style = .{ .pieces = &american_animals, .pattern = .canada, .continent = .north_america, .field = 0x9E2337FF, .ornament = 0xFFF3DFFF, .icons = .{ .beaver, .moose, .evergreen, .bear } };
    const taiwan: Style = .{ .pieces = &chinese_zodiac, .pattern = .taiwan, .continent = .asia, .field = 0x1F6E66FF, .ornament = 0xFFE3A3FF, .icons = .{ .bubble_tea, .lantern, .dumpling, .pineapple } };
    const china: Style = .{ .pieces = &chinese_zodiac, .pattern = .china, .continent = .asia, .field = 0x9E1B1EFF, .ornament = 0xF2C14EFF, .icons = .{ .dragon, .panda, .tea, .lantern } };
    const japan: Style = .{ .pieces = &japanese_zodiac, .pattern = .japan, .continent = .asia, .field = 0x22385FFF, .ornament = 0xF5F1E6FF, .icons = .{ .torii, .fuji, .blossom, .japanese_castle } };
    const thailand: Style = .{ .pieces = &thai_zodiac, .pattern = .thailand, .continent = .asia, .field = 0x4B2A7BFF, .ornament = 0xF5C542FF, .icons = .{ .elephant, .tuk_tuk, .mango, .palm } };
    const sweden: Style = .{ .pieces = &western_zodiac, .pattern = .sweden, .continent = .europe, .field = 0x0B5A94FF, .ornament = 0xFFCD00FF, .icons = .{ .horse, .sailboat, .moose, .strawberry } };
    const germany: Style = .{ .pieces = &western_zodiac, .pattern = .germany, .continent = .europe, .field = 0x262626FF, .ornament = 0xF2B90FFF, .icons = .{ .pretzel, .beer, .bear, .castle } };
    const france: Style = .{ .pieces = &western_zodiac, .pattern = .france, .continent = .europe, .field = 0x27408BFF, .ornament = 0xF0D98CFF, .icons = .{ .croissant, .wine, .palette, .baguette } };
    const switzerland: Style = .{ .pieces = &western_zodiac, .pattern = .switzerland, .continent = .europe, .field = 0xC8281EFF, .ornament = 0xFFFFFFFF, .icons = .{ .mountain, .cheese, .chocolate, .cow } };
    const czechia: Style = .{ .pieces = &western_zodiac, .pattern = .czechia, .continent = .europe, .field = 0x7A2331FF, .ornament = 0xF3E3C3FF, .icons = .{ .castle, .beer, .violin, .masks } };
    const ukraine: Style = .{ .pieces = &western_zodiac, .pattern = .ukraine, .continent = .europe, .field = 0xF7F3E8FF, .ornament = 0xB3202AFF, .icons = .{ .sunflower, .wheat, .egg, .dumpling } };
};

/// Names run from the cheapest square to the most expensive.
pub const Theme = struct {
    name: [:0]const u8,
    style: *const Style,
    currency: []const u8,
    board: u32,
    accent: u32,
    streets: [22][]const u8,
    stations: [4][]const u8,
    utilities: [2][]const u8,
};

pub const all = [_]Theme{
    .{
        .name = "Ho Chi Minh City",
        .style = &styles.vietnam,
        .currency = "₫",
        .board = 0xFFF3D6FF,
        .accent = 0xC8102EFF,
        .streets = .{
            "Hoc Mon",      "Cu Chi",
            "Binh Tan",     "Tan Phu",
            "Go Vap",       "Phu Nhuan",
            "Binh Thanh",   "Tan Binh",
            "Cholon",       "Nguyen Trai",
            "An Dong",      "Bui Vien",
            "Pham Ngu Lao", "Ben Thanh Market",
            "Thao Dien",    "Phu My Hung",
            "Thu Thiem",    "Pasteur Street",
            "Hai Ba Trung", "Le Loi",
            "Nguyen Hue",   "Dong Khoi",
        },
        .stations = .{ "Saigon Station", "Ben Thanh Metro", "Mien Dong Terminal", "Tan Son Nhat Airport" },
        .utilities = .{ "Saigon Power", "Saigon Water" },
    },
    .{
        .name = "Helsinki",
        .style = &styles.finland,
        .currency = "€",
        .board = 0xEAF3FAFF,
        .accent = 0x1D5FA8FF,
        .streets = .{
            "Hanko",           "Raseborg",
            "Lohja",           "Hyvinkaa",
            "Jarvenpaa",       "Kerava",
            "Tuusula",         "Vantaa",
            "Porvoo Old Town", "Tikkurila",
            "Nuuksio",         "Itakeskus",
            "Arabia",          "Kallio",
            "Tapiola",         "Otaniemi",
            "Lauttasaari",     "Toolo",
            "Punavuori",       "Kamppi",
            "Kaivopuisto",     "Esplanadi",
        },
        .stations = .{ "Helsinki Central", "Pasila Station", "West Harbour", "Helsinki Airport" },
        .utilities = .{ "Helsinki Power", "Helsinki Water" },
    },
    .{
        .name = "Seattle",
        .style = &styles.usa,
        .currency = "$",
        .board = 0xE9F2ECFF,
        .accent = 0x2C7A5BFF,
        .streets = .{
            "Rainier Beach",    "White Center",
            "Georgetown",       "Beacon Hill",
            "SoDo",             "Northgate",
            "Lake City",        "University District",
            "Ballard",          "Fremont",
            "Wallingford",      "Chinatown",
            "Pioneer Square",   "First Hill",
            "Green Lake",       "Magnolia",
            "Alki Beach",       "Capitol Hill",
            "Queen Anne",       "Belltown",
            "South Lake Union", "Pike Place",
        },
        .stations = .{ "King Street Station", "Westlake Station", "Colman Dock", "Sea-Tac Airport" },
        .utilities = .{ "City Light", "Seattle Water" },
    },
    .{
        .name = "New York",
        .style = &styles.usa,
        .currency = "$",
        .board = 0xFFF0DAFF,
        .accent = 0xA55321FF,
        .streets = .{
            "City Island",       "Coney Island",
            "Jackson Heights",   "Astoria",
            "Flushing",          "Rockaway Beach",
            "Sunset Park",       "Red Hook",
            "Harlem",            "Washington Heights",
            "Greenpoint",        "Williamsburg",
            "Park Slope",        "DUMBO",
            "Chinatown",         "Lower East Side",
            "East Village",      "Chelsea",
            "Greenwich Village", "SoHo",
            "Central Park",      "Times Square",
        },
        .stations = .{ "Grand Central", "Penn Station", "Staten Island Ferry", "JFK Airport" },
        .utilities = .{ "Con Edison", "New York Water" },
    },
    .{
        .name = "Toronto",
        .style = &styles.canada,
        .currency = "C$",
        .board = 0xF6EAF0FF,
        .accent = 0x9D3352FF,
        .streets = .{
            "Rexdale",             "Weston",
            "Scarborough Bluffs",  "Guildwood",
            "The Junction",        "High Park",
            "Roncesvalles",        "Leslieville",
            "The Beaches",         "Riverdale",
            "Cabbagetown",         "Greektown",
            "Kensington Market",   "Chinatown",
            "Little Italy",        "Queen West",
            "Distillery District", "St. Lawrence Market",
            "Toronto Islands",     "Harbourfront",
            "Yorkville",           "CN Tower",
        },
        .stations = .{ "Union Station", "Bloor-Yonge Subway", "Jack Layton Ferry", "Pearson Airport" },
        .utilities = .{ "Toronto Hydro", "Toronto Water" },
    },
    .{
        .name = "Vancouver",
        .style = &styles.canada,
        .currency = "C$",
        .board = 0xE8F3EEFF,
        .accent = 0x246D63FF,
        .streets = .{
            "Marpole",          "Renfrew",
            "Hastings-Sunrise", "Fraser Street",
            "Victoria Drive",   "Commercial Drive",
            "Main Street",      "Mount Pleasant",
            "Punjabi Market",   "Kerrisdale",
            "Chinatown",        "Gastown",
            "English Bay",      "West End",
            "Kitsilano",        "Point Grey",
            "Olympic Village",  "False Creek",
            "Granville Island", "Yaletown",
            "Stanley Park",     "Coal Harbour",
        },
        .stations = .{ "Waterfront Station", "Pacific Central Station", "SeaBus Ferry", "Vancouver Airport" },
        .utilities = .{ "BC Hydro", "Vancouver Water" },
    },
    .{
        .name = "Taipei",
        .style = &styles.taiwan,
        .currency = "NT$",
        .board = 0xF1F0FAFF,
        .accent = 0x5B4B9AFF,
        .streets = .{
            "Wanhua",          "Guandu",
            "Muzha",           "Jingmei",
            "Neihu",           "Beitou",
            "Tianmu",          "Shilin Market",
            "Dadaocheng",      "Dihua Street",
            "Ningxia Market",  "Ximending",
            "Longshan Temple", "Raohe Market",
            "Gongguan",        "Yongkang Street",
            "Daan Park",       "Zhongshan",
            "Dunhua Road",     "Zhongxiao Road",
            "Xinyi",           "Taipei 101",
        },
        .stations = .{ "Taipei Main Station", "Songshan Station", "Nangang Station", "Songshan Airport" },
        .utilities = .{ "Taiwan Power", "Taipei Water" },
    },
    .{
        .name = "Hanoi",
        .style = &styles.vietnam,
        .currency = "₫",
        .board = 0xFFF8E1FF,
        .accent = 0xB7791FFF,
        .streets = .{
            "Dong Anh",         "Gia Lam",
            "Long Bien",        "Hoang Mai",
            "Ha Dong",          "Thanh Xuan",
            "Cau Giay",         "My Dinh",
            "Dong Da",          "Kham Thien",
            "Dong Xuan Market", "Hang Dao",
            "Hang Gai",         "Ta Hien",
            "Kim Ma",           "Lieu Giai",
            "West Lake",        "Ba Trieu",
            "Phan Dinh Phung",  "Ba Dinh Square",
            "Trang Tien",       "Hoan Kiem Lake",
        },
        .stations = .{ "Hanoi Station", "Long Bien Station", "Cat Linh Metro", "Noi Bai Airport" },
        .utilities = .{ "Hanoi Power", "Hanoi Water" },
    },
    .{
        .name = "Nanjing",
        .style = &styles.china,
        .currency = "¥",
        .board = 0xFAF0F6FF,
        .accent = 0x9B2C6FFF,
        .streets = .{
            "Lishui",        "Gaochun",
            "Luhe",          "Pukou",
            "Jiangning",     "Qixia Temple",
            "Yanziji",       "Xianlin",
            "Zhonghua Gate", "Laomendong",
            "Yuhuatai",      "Fuzimiao",
            "Qinhuai River", "Zhanyuan Garden",
            "Xuanwu Lake",   "Jiming Temple",
            "Hunan Road",    "Purple Mountain",
            "Ming Xiaoling", "Zhongshan Road",
            "Hexi",          "Xinjiekou",
        },
        .stations = .{ "Nanjing Station", "Nanjing South", "Zhongshan Wharf", "Lukou Airport" },
        .utilities = .{ "Nanjing Power", "Nanjing Water" },
    },
    .{
        .name = "Hangzhou",
        .style = &styles.china,
        .currency = "¥",
        .board = 0xEFF7EAFF,
        .accent = 0x3C8D5AFF,
        .streets = .{
            "Linan",            "Fuyang",
            "Yuhang",           "Xiaoshan",
            "Linping",          "Gongshu",
            "Grand Canal",      "Xiaohe Street",
            "Xixi Wetland",     "Liangzhu",
            "Longjing Village", "Hefang Street",
            "Wushan",           "Zhongshan Road",
            "Lingyin Temple",   "Leifeng Pagoda",
            "Su Causeway",      "Hubin Road",
            "Nanshan Road",     "Beishan Street",
            "Qianjiang",        "West Lake",
        },
        .stations = .{ "Hangzhou Station", "Hangzhou East", "Hangzhou West", "Xiaoshan Airport" },
        .utilities = .{ "Hangzhou Power", "Hangzhou Water" },
    },
    .{
        .name = "Tokyo",
        .style = &styles.japan,
        .currency = "¥",
        .board = 0xFFF1F3FF,
        .accent = 0xBC002DFF,
        .streets = .{
            "Adachi",     "Katsushika",
            "Kita-Senju", "Nerima",
            "Itabashi",   "Koenji",
            "Nakano",     "Shimokitazawa",
            "Asakusa",    "Ueno",
            "Akihabara",  "Ikebukuro",
            "Shinjuku",   "Harajuku",
            "Ebisu",      "Meguro",
            "Daikanyama", "Shibuya",
            "Roppongi",   "Azabu",
            "Marunouchi", "Ginza",
        },
        .stations = .{ "Tokyo Station", "Shinagawa Station", "Haneda Airport", "Narita Airport" },
        .utilities = .{ "Tokyo Power", "Tokyo Water" },
    },
    .{
        .name = "Bangkok",
        .style = &styles.thailand,
        .currency = "฿",
        .board = 0xFFF6DDFF,
        .accent = 0x7B3FA0FF,
        .streets = .{
            "Nong Chok",     "Min Buri",
            "Bang Khae",     "Lat Krabang",
            "Bang Na",       "Chatuchak Market",
            "Lat Phrao",     "Ratchada",
            "Khao San Road", "Banglamphu",
            "Dusit",         "Yaowarat",
            "Sampheng",      "Pak Khlong Talat",
            "On Nut",        "Ekkamai",
            "Thong Lo",      "Silom",
            "Sathorn",       "Asok",
            "Wireless Road", "Siam Square",
        },
        .stations = .{ "Hua Lamphong", "Krung Thep Aphiwat", "Don Mueang Airport", "Suvarnabhumi Airport" },
        .utilities = .{ "Bangkok Power", "Bangkok Water" },
    },
    .{
        .name = "Stockholm",
        .style = &styles.sweden,
        .currency = "kr ",
        .board = 0xFFFBE3FF,
        .accent = 0x006AA7FF,
        .streets = .{
            "Rinkeby",      "Tensta",
            "Farsta",       "Skarholmen",
            "Kista",        "Arsta",
            "Hagersten",    "Aspudden",
            "Hammarby",     "Liljeholmen",
            "Solna",        "Hornstull",
            "SoFo",         "Gotgatan",
            "Fridhemsplan", "Kungsholmen",
            "Vasastan",     "Gamla Stan",
            "Djurgarden",   "Sveavagen",
            "Stureplan",    "Strandvagen",
        },
        .stations = .{ "Stockholm Central", "Stockholm South", "Bromma Airport", "Arlanda Airport" },
        .utilities = .{ "Stockholm Power", "Stockholm Water" },
    },
    .{
        .name = "Berlin",
        .style = &styles.germany,
        .currency = "€",
        .board = 0xF4F1EAFF,
        .accent = 0xB8860BFF,
        .streets = .{
            "Marzahn",           "Spandau",
            "Lichtenberg",       "Koepenick",
            "Tegel",             "Wedding",
            "Moabit",            "Neukoelln",
            "Kreuzberg",         "Friedrichshain",
            "East Side Gallery", "Prenzlauer Berg",
            "Mauerpark",         "Hackescher Markt",
            "Schoeneberg",       "Charlottenburg",
            "Ku'damm",           "Alexanderplatz",
            "Gendarmenmarkt",    "Potsdamer Platz",
            "Friedrichstrasse",  "Unter den Linden",
        },
        .stations = .{ "Berlin Central", "Ostbahnhof", "Zoo Station", "Brandenburg Airport" },
        .utilities = .{ "Berlin Power", "Berlin Water" },
    },
    .{
        .name = "Paris",
        .style = &styles.france,
        .currency = "€",
        .board = 0xF7F3EEFF,
        .accent = 0x3A506BFF,
        .streets = .{
            "Belleville",         "Menilmontant",
            "La Villette",        "Barbes",
            "Pigalle",            "Bastille",
            "Oberkampf",          "Republique",
            "Bercy",              "Latin Quarter",
            "Montparnasse",       "Montmartre",
            "Canal Saint-Martin", "Grands Boulevards",
            "Le Marais",          "Rue de Rivoli",
            "Les Halles",         "Saint-Germain",
            "Trocadero",          "Opera",
            "Avenue Montaigne",   "Champs-Elysees",
        },
        .stations = .{ "Gare du Nord", "Gare de Lyon", "Gare de l'Est", "Gare Saint-Lazare" },
        .utilities = .{ "Paris Power", "Paris Water" },
    },
    .{
        .name = "Zurich",
        .style = &styles.switzerland,
        .currency = "CHF ",
        .board = 0xF5F7FAFF,
        .accent = 0xD52B1EFF,
        .streets = .{
            "Schwamendingen", "Affoltern",
            "Altstetten",     "Oerlikon",
            "Albisrieden",    "Wiedikon",
            "Wipkingen",      "Hoengg",
            "Langstrasse",    "Helvetiaplatz",
            "Idaplatz",       "Zurich West",
            "Hardbruecke",    "Escher-Wyss",
            "Seefeld",        "Enge",
            "Bellevue",       "Niederdorf",
            "Limmatquai",     "Lindenhof",
            "Paradeplatz",    "Bahnhofstrasse",
        },
        .stations = .{ "Zurich Central", "Stadelhofen", "Uetliberg Railway", "Zurich Airport" },
        .utilities = .{ "Zurich Power", "Zurich Water" },
    },
    .{
        .name = "Praha",
        .style = &styles.czechia,
        .currency = "Kč ",
        .board = 0xFBF1E6FF,
        .accent = 0xA44A3FFF,
        .streets = .{
            "Haje",             "Cerny Most",
            "Prosek",           "Modrany",
            "Strasnice",        "Zizkov",
            "Vrsovice",         "Nusle",
            "Holesovice",       "Letna",
            "Dejvice",          "Karlin",
            "Smichov",          "Vinohrady",
            "Vysehrad",         "Kampa Island",
            "Petrin Hill",      "Charles Bridge",
            "Old Town Square",  "Prague Castle",
            "Wenceslas Square", "Parizska",
        },
        .stations = .{ "Main Station", "Holesovice Station", "Smichov Station", "Vaclav Havel Airport" },
        .utilities = .{ "Prague Power", "Prague Water" },
    },
    .{
        .name = "Kiev",
        .style = &styles.ukraine,
        .currency = "₴",
        .board = 0xFFF9D9FF,
        .accent = 0x1F6FC4FF,
        .streets = .{
            "Troieshchyna",       "Borshchahivka",
            "Obolon",             "Darnytsia",
            "Sviatoshyn",         "Livoberezhna",
            "Rusanivka",          "Hydropark",
            "Lukianivka",         "Shuliavka",
            "Solomianka",         "Podil",
            "Kontraktova Square", "Andriivskyi Descent",
            "Golden Gate",        "Shevchenko Park",
            "Volodymyrska",       "Bessarabska",
            "Lypky",              "Pechersk",
            "Maidan Square",      "Khreshchatyk",
        },
        .stations = .{ "Central Station", "Darnytsia Station", "Zhuliany Airport", "Boryspil Airport" },
        .utilities = .{ "Kiev Power", "Kiev Water" },
    },
};

test "every theme has 28 distinct English-alphabet names" {
    try std.testing.expectEqual(18, all.len);
    for (all) |theme| {
        const names = theme.streets ++ theme.stations ++ theme.utilities;
        for (names, 0..) |name, i| {
            try std.testing.expect(name.len > 0 and name.len <= 24);
            for (name) |c| try std.testing.expect(std.ascii.isPrint(c));
            for (names[0..i]) |other| try std.testing.expect(!std.mem.eql(u8, name, other));
        }
    }
}

test "no piece set repeats a piece" {
    for (all) |theme| {
        const icons = theme.style.pieces.icons;
        for (icons, 0..) |icon, i| try std.testing.expectEqual(null, std.mem.indexOfScalar(Icon, icons[0..i], icon));
    }
}
