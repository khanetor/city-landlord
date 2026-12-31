const std = @import("std");
const rl = @import("raylib");
const rules = @import("rules");
const ui = @import("ui.zig");
const art = @import("art.zig");
const board_view = @import("board_view.zig");
const cityscape = @import("cityscape.zig");
const Music = @import("music.zig").Music;
const window = @import("window.zig");
const systemone = @import("systemone.zig");
const Settings = @import("settings.zig").Settings;

const Game = rules.Game;
const squares = rules.board.squares;
const themes = rules.themes;
const max_players = rules.max_players;
const text = ui.text;
const button = ui.button;
const styledButton = ui.styledButton;
const ink = ui.ink;

const panel_x = board_view.margin * 2 + board_view.size + 10;
const panel_w = window.width - panel_x - 20;

const city_rows = [_]struct { continent: rules.Continent, label: []const u8 }{
    .{ .continent = .asia, .label = "Asia" },
    .{ .continent = .europe, .label = "Europe" },
    .{ .continent = .north_america, .label = "North America" },
};
const city_columns = 7;

/// Seconds the dice tumble, and then lie still before the piece moves.
const tumble_time = 1.3;
const rest_time = 0.5;
/// Seconds a piece takes for each square.
const step_time = 0.25;
/// Seconds between the moves of a computer player.
const bot_pause = 1;

const default_names = [max_players][]const u8{ "Player 1", "Player 2", "Player 3", "Player 4", "Player 5", "Player 6" };

const App = struct {
    theme: usize = 0,
    count: usize = 2,
    bots: [max_players]bool = .{ false, true, true, true, true, true },
    /// Typed names, zero-terminated. The running game points into these.
    names: [max_players][16:0]u8 = @splat(@splat(0)),
    /// Positions in the city's piece set, so everyone's piece follows when the city changes.
    pieces: [max_players]u8 = .{ 0, 1, 2, 3, 4, 5 },
    /// The seat whose name is being typed.
    editing: ?usize = null,
    game: ?Game = null,
    selected: ?u8 = null,
    trade: ?rules.Trade = null,
    confirm_quit: bool = false,
    toggle_fullscreen: bool = false,
    /// Where each token is drawn while it walks to its real square.
    shown: [max_players]u8 = @splat(0),
    move_index: usize = 0,
    move_revision: usize = 0,
    /// Seconds until the piece starts to move.
    roll_left: f32 = 0,
    /// Everyone's cash before the roll, shown until the piece arrives.
    before_roll: [max_players]rules.Player = undefined,
    timer: f32 = 0,
    music: Music = .{},
    settings: Settings = .{},
    /// Has the server the token belongs to.
    old_settings: Settings = .{},
    show_settings: bool = false,
    /// The settings box being typed in.
    editing_setting: ?usize = null,
    settings_notice: ?[]const u8 = null,
    save_failed: bool = false,
    client: systemone.Client = undefined,
    /// The models at the URL in the settings; null while the server has not answered.
    models: ?systemone.Models = null,
    models_scroll: i32 = 0,
    /// The model is answering a test question before the game starts.
    checking: bool = false,
    /// Why the model did not answer.
    failure: ?[]const u8 = null,
    /// The last trade a computer player refused.
    refused: ?rules.Trade = null,

    fn name(app: *const App, seat: usize) []const u8 {
        const typed = std.mem.trim(u8, std.mem.sliceTo(&app.names[seat], 0), " ");
        return if (typed.len > 0) typed else default_names[seat];
    }

    fn start(app: *App, seed: u64) void {
        var seats: [max_players]rules.Seat = undefined;
        for (seats[0..app.count], 0..) |*seat, i| seat.* = .{ .name = app.name(i), .bot = app.bots[i] };
        app.game = .init(&themes[app.theme], seats[0..app.count], seed);
        app.shown = @splat(0);
        app.move_index = 0;
        app.move_revision = 0;
        app.roll_left = 0;
        app.editing = null;
        app.selected = null;
        app.trade = null;
        app.confirm_quit = false;
        app.refused = null;
    }

    fn roll(app: *App, g: *Game) void {
        app.before_roll = g.players;
        app.roll_left = tumble_time + rest_time;
        g.roll();
    }

    /// The game without what the dice and the walking piece have yet to show.
    fn revealed(app: *const App, g: *const Game) Game {
        var seen = g.*;
        seen.players = app.before_roll;
        var hidden: usize = 0;
        for (g.activitySince(app.move_revision)) |line| {
            if (app.roll_left > 0 or line.move_count > app.move_index) hidden += 1 else seen.me().cash += line.cash_change;
        }
        const shown = g.log.len - hidden;
        @memset(seen.log[0..hidden], .{});
        @memcpy(seen.log[hidden..], g.log[0..shown]);
        return seen;
    }

    fn hasBots(app: *const App) bool {
        return std.mem.indexOfScalar(bool, app.bots[0..app.count], true) != null;
    }

    fn ask(app: *App, g: *Game, options: []const rules.bot.Action) void {
        app.failure = null;
        var body: std.Io.Writer = .fixed(&app.client.body);
        rules.bot.writeRequest(g, options, app.settings.getModel(), &body) catch unreachable;
        app.client.ask(app.settings.getUrl(), app.settings.getToken(), body.end) catch |err| {
            app.failure = app.client.explain(err);
        };
    }

    /// Returns the next move. Asks the model when there is a choice, and returns null until it has answered.
    fn decide(app: *App, g: *Game) ?rules.bot.Action {
        const answer = if (app.client.pending == null) null else app.client.poll() orelse return null;
        var buf: [rules.bot.max_actions]rules.bot.Action = undefined;
        const options = rules.bot.actions(g, &buf);
        if (options.len == 1) return options[0];
        if (answer) |a| switch (a) {
            .choice => |key| {
                if (rules.bot.findAction(options, key)) |action| return action;
                app.failure = "The model chose a move that is not possible.";
            },
            .failure => |message| app.failure = message,
        } else app.ask(g, options);
        return null;
    }

    fn stopAsking(app: *App) void {
        app.client.cancel();
        app.checking = false;
        app.failure = null;
    }

    /// Moves a seat on to the next playing piece nobody has.
    fn nextPiece(app: *App, seat: usize) void {
        var i = app.pieces[seat];
        while (std.mem.indexOfScalar(u8, &app.pieces, i) != null) i = (i + 1) % 12;
        app.pieces[seat] = i;
    }

    fn piece(app: *const App, seat: usize) art.Icon {
        return themes[app.theme].style.pieces.icons[app.pieces[seat]];
    }
};

pub fn main(init: std.process.Init) !void {
    rl.setConfigFlags(.{ .window_highdpi = true, .msaa_4x_hint = true, .vsync_hint = true, .window_resizable = true });
    rl.initWindow(window.width, window.height, "City Landlord");
    defer rl.closeWindow();
    rl.setExitKey(.null);
    rl.setTargetFPS(60);
    try ui.init();
    defer ui.deinit();
    try art.init();
    defer art.deinit();

    var app: App = .{ .music = .init() };
    app.settings = Settings.load(init.io, init.gpa, init.environ_map) catch blk: {
        app.failure = "Your saved AI settings could not be read. Check AI settings before you start.";
        break :blk .{};
    };
    defer app.music.deinit();
    app.client = .{ .io = init.io, .gpa = init.gpa };
    defer app.client.cancel();
    while (!rl.windowShouldClose()) {
        // Between frames, because it changes the size of what is being drawn on.
        if (app.toggle_fullscreen) window.toggleFullscreen();
        app.toggle_fullscreen = false;
        window.trackPointer();
        try art.useTheme(&themes[app.theme]);
        app.music.update(&themes[app.theme]);
        rl.beginDrawing();
        defer rl.endDrawing();
        rl.beginMode2D(window.camera());
        defer rl.endMode2D();
        if (app.show_settings) {
            if (drawSettings(&app)) saveSettings(&app, init);
            if (!app.show_settings) app.client.cancel();
        } else if (app.game) |*g| {
            play(&app, g);
        } else {
            var seed: u64 = undefined;
            init.io.random(std.mem.asBytes(&seed));
            if (setup(&app, seed)) break;
        }
    }
}

fn backdrop(theme: *const rules.Theme) void {
    rl.clearBackground(rl.getColor(theme.style.field));
    art.wallpaper(window.area(), 48, rl.fade(rl.getColor(theme.style.ornament), 0.35));
}

fn card(theme: *const rules.Theme) void {
    backdrop(theme);
    rl.drawRectangleRounded(.init(135, 32, 1010, 744), 0.06, 12, ui.outline);
    rl.drawRectangleRounded(.init(140, 30, 1000, 736), 0.055, 12, rl.getColor(theme.board));
    rl.drawRectangleRounded(.init(168, 47, 944, 82), 0.52, 12, ui.outline);
    rl.drawRectangleRounded(.init(171, 49, 938, 73), 0.48, 12, rl.colorLerp(rl.getColor(theme.style.field), ui.outline, 0.65));
    art.wallpaper(.init(382, 54, 516, 61), 34, rl.fade(rl.getColor(theme.style.ornament), 0.14));
    ui.textCentered("CITY LANDLORD", 382, 56, 516, 54, ui.outline);
    ui.textCentered("CITY LANDLORD", 382, 51, 516, 54, rl.getColor(0xffe28aff));
    for ([_]f32{ 223, 309, 971, 1057 }, theme.style.icons) |x, which| art.icon(which, .init(x, 85), 60);
}

const exposed_token = "Others on the network could read your AI token. Use an https:// URL if the server has one.";

fn openSettings(app: *App) void {
    app.stopAsking();
    app.editing = null;
    app.editing_setting = null;
    app.settings_notice = null;
    app.save_failed = false;
    app.old_settings = app.settings;
    app.show_settings = true;
}

/// Keeps the player on the screen when their token was for another server.
fn droppedToken(app: *App) bool {
    if (!app.settings.dropOldToken(&app.old_settings)) return false;
    app.old_settings = app.settings;
    app.settings_notice = "The old token was removed because the URL changed. Enter a token if this server needs one.";
    return true;
}

fn findModels(app: *App) void {
    app.client.cancel();
    app.settings_notice = null;
    _ = droppedToken(app);
    // From here on the token has been used with this URL.
    app.old_settings = app.settings;
    app.models = null;
    app.models_scroll = 0;
    app.client.askModels(app.settings.getUrl(), app.settings.getToken()) catch |err| {
        app.models = .{ .failure = app.client.explain(err) };
    };
}

fn saveSettings(app: *App, init: std.process.Init) void {
    if (droppedToken(app)) return;
    app.settings.save(init.io, init.gpa, init.environ_map) catch {
        app.save_failed = true;
        app.settings_notice = "The settings could not be saved. They apply until you close the game.";
        return;
    };
    app.show_settings = false;
}

/// Returns true when the player is done.
fn drawSettings(app: *App) bool {
    card(&themes[app.theme]);
    text("AI settings", .{}, 200, 150, 26, ink);
    text("Computer players let a System One decision model choose their moves.", .{}, 200, 190, 18, ink);
    text("It can run on this computer with Ollama, or on a server.", .{}, 200, 214, 18, ink);

    const s = &app.settings;
    const fields = [_]struct { [:0]u8, []const u8, []const u8 }{
        .{ &s.url, "Server URL", "Required. A local Ollama is at http://localhost:11434." },
        .{ &s.token, "Token", "Leave empty when the server needs none, like a local Ollama." },
        .{ &s.model, "Model", "Required. Choose one of the server's models or type a name. For a local Ollama, first run: ollama pull d1:3b" },
    };
    const model_field = 2;
    const was_choosing = app.editing_setting == model_field;
    const list = modelList(app);
    const over_list = was_choosing and list.height > 0 and rl.checkCollisionPointRec(rl.getMousePosition(), list);
    for (fields, 0..) |field, i| {
        const value, const label, const hint = field;
        const y: f32 = @floatFromInt(262 + i * 110);
        const editing = app.editing_setting == i;
        const bounds: rl.Rectangle = .init(200, y + 26, 880, 36);
        text("{s}", .{label}, 200, y, 20, ink);
        text("{s}", .{hint}, 200, y + 68, 16, ink);
        // The token stays hidden unless it is being changed.
        var hidden: [12:0]u8 = @splat('*');
        const shown = if (i == 1 and !editing and value[0] != 0) &hidden else value;
        const pasting = editing and pasteKey();
        if (pasting) app.settings_notice = paste(value);
        // Without the paste key the box would add the same text again.
        if (ui.nameBox(bounds, shown, editing and !pasting) and !pasting and !over_list) app.editing_setting = if (editing) null else i;
    }
    rl.drawTriangle(.init(1052, 522), .init(1059, 531), .init(1066, 522), ink);
    if (rl.isKeyPressed(.tab)) app.editing_setting = if (app.editing_setting) |i| (i + 1) % fields.len else 0;

    if (app.settings_notice) |notice| ui.textFit(notice, 200, 606, 880, 18, .red);
    if (s.tokenExposed()) ui.textFit(exposed_token, 200, 634, 880, 18, .red);
    if (app.save_failed and button(true, 880, 690, 200, "Continue", .{})) app.show_settings = droppedToken(app);
    const save = styledButton(.primary, true, 540, 690, 200, "Save", .{});
    if (app.editing_setting == model_field) {
        if (!was_choosing) findModels(app);
        drawModels(app);
    }
    return save;
}

/// Where the list of models opens; it has no height without models.
fn modelList(app: *const App) rl.Rectangle {
    const rows: usize = if (app.models) |models| switch (models) {
        .names => |names| @min(names.len, 4),
        .failure => 0,
    } else 0;
    return .init(200, 548, 880, if (rows == 0) 0 else @floatFromInt(rows * ui.list_row + 4));
}

fn drawModels(app: *App) void {
    if (app.models == null) app.models = app.client.pollModels();
    const message = if (app.models) |models| switch (models) {
        .names => |names| {
            var active: i32 = -1;
            for (names, 0..) |name, i| if (std.mem.eql(u8, std.mem.span(name), app.settings.getModel())) {
                active = @intCast(i);
            };
            if (ui.listBox(modelList(app), names, &app.models_scroll, active)) |i| {
                app.settings.model = app.client.names[i];
                app.editing_setting = null;
            }
            return;
        },
        .failure => |failure| failure,
    } else "Looking for models...";
    ui.panel(.init(200, 548, 880, 36));
    ui.textFit(message, 210, 557, 860, 18, if (app.models == null) ink else .red);
}

fn pasteKey() bool {
    if (!rl.isKeyPressed(.v)) return false;
    for ([_]rl.KeyboardKey{ .left_super, .right_super, .left_control, .right_control }) |key| if (rl.isKeyDown(key)) return true;
    return false;
}

/// Replaces the whole value with the clipboard. Returns why it did not.
fn paste(value: [:0]u8) ?[]const u8 {
    const clipboard = std.mem.span(@as(?[*:0]const u8, rl.cdef.GetClipboardText()) orelse return "The clipboard has no text.");
    const pasted = std.mem.trim(u8, clipboard, " \r\n\t");
    if (pasted.len == 0) return "The clipboard has no text.";
    if (pasted.len > value.len) return "The copied text is too long.";
    for (pasted) |c| if (std.ascii.isControl(c)) return "The copied text has more than one line.";
    @memset(value, 0);
    @memcpy(value[0..pasted.len], pasted);
    return null;
}

fn setup(app: *App, seed: u64) bool {
    const theme = &themes[app.theme];
    card(theme);

    text("Choose a city", .{}, 200, 144, 23, ink);
    for (city_rows, 0..) |row, line| {
        const y: f32 = @floatFromInt(177 + line * 48);
        rl.drawRectangleRounded(.init(190, y - 4, 900, 44), 0.45, 8, rl.fade(ui.outline, 0.08));
        ui.textFit(row.label, 202, y + 8, 116, 18, ink);
        const pitch = @divTrunc(764, city_columns);
        var col: usize = 0;
        for (themes, 0..) |t, i| {
            if (t.style.continent != row.continent) continue;
            const x: f32 = @floatFromInt(324 + col * pitch);
            if (styledButton(if (i == app.theme) .selected else .neutral, true, x, y, pitch - 6, "{s}", .{t.name})) app.theme = i;
            col += 1;
        }
    }

    text("Players", .{}, 200, 335, 24, ink);
    for (2..max_players + 1) |n| {
        const x: f32 = @floatFromInt(300 + (n - 2) * 70);
        if (styledButton(if (n == app.count) .selected else .neutral, true, x, 330, 60, "{d}", .{n})) app.count = n;
    }
    text("Pieces: {s}. Click a piece to change it. Everyone takes turns on this computer.", .{theme.style.pieces.name}, 200, 388, 18, ink);
    for (0..app.count) |i| drawSeat(app, i, @floatFromInt(200 + (i % 2) * 455), @floatFromInt(425 + (i / 2) * 72));

    if (button(true, 880, 330, 200, "AI settings", .{})) openSettings(app);
    const bots = app.hasBots();
    const missing = bots and !app.settings.complete();
    const problem: []const u8 = if (missing) "Computer players need an AI model. Enter its URL and name in AI settings." else app.failure orelse "";
    if (bots) ui.textFit(problem, 200, 654, 880, 18, .red);
    if (bots and app.settings.tokenExposed()) ui.textFit(exposed_token, 200, 628, 880, 18, .red);

    musicButton(&app.music, 200, 690, 200);
    fullscreenButton(app, 427, 690, 200);
    const label = if (app.checking) "Checking the AI..." else "Start game";
    if (styledButton(.primary, !app.checking and !missing, 653, 690, 200, "{s}", .{label})) {
        app.failure = null;
        app.checking = bots;
        if (!bots) app.start(seed);
    }
    if (app.checking and !bots) app.stopAsking();
    if (app.checking) {
        // Any question will do to see that the model answers.
        var g: Game = .init(theme, &.{ .{ .name = "A" }, .{ .name = "B" } }, seed);
        g.me().pos = 1;
        g.phase = .buy;
        if (app.decide(&g)) |_| {
            app.checking = false;
            app.start(seed);
        } else if (app.failure != null) app.checking = false;
    }
    return styledButton(.danger, true, 880, 690, 200, "Quit", .{});
}

fn musicButton(music: *Music, x: f32, y: f32, w: f32) void {
    const limited = music.cues[0] == null or music.cues[1] == null or (music.theme != null and music.sound == null);
    const label = if (!music.ready) "Audio unavailable" else if (music.muted) "Audio: off" else if (limited) "Audio: limited" else "Audio: on";
    if (button(music.ready, x, y, w, "{s}", .{label})) music.toggle();
}

fn fullscreenButton(app: *App, x: f32, y: f32, w: f32) void {
    if (button(true, x, y, w, "Fullscreen: {s}", .{if (window.isFullscreen()) "on" else "off"})) app.toggle_fullscreen = true;
}

fn drawSeat(app: *App, i: usize, x: f32, y: f32) void {
    rl.drawRectangleRounded(.init(x - 7, y - 12, 427, 60), 0.48, 8, rl.fade(ui.outline, 0.08));
    const center: rl.Vector2 = .init(x + 28, y + 18);
    const hovered = rl.checkCollisionPointCircle(rl.getMousePosition(), center, 28);
    art.token(i, app.piece(i), center, if (hovered) 30 else 28);
    if (hovered and rl.isMouseButtonPressed(.left)) app.nextPiece(i);

    const editing = app.editing == i;
    if (ui.nameBox(.init(x + 68, y, 210, 36), &app.names[i], editing)) app.editing = if (editing) null else i;
    if (!editing and app.names[i][0] == 0) text("{s}", .{default_names[i]}, x + 78, y + 9, 18, rl.fade(ink, 0.55));
    if (styledButton(if (app.bots[i]) .neutral else .selected, true, x + 288, y, 122, "{s}", .{if (app.bots[i]) "Computer" else "Human"})) app.bots[i] = !app.bots[i];
}

fn play(app: *App, g: *Game) void {
    app.timer += rl.getFrameTime();
    if (app.roll_left > 0) {
        app.roll_left -= rl.getFrameTime();
        app.timer = 0;
        if (app.roll_left <= 0) playCues(app, g);
    }
    const walking = app.roll_left > 0 or walkTokens(app, g);
    const seen = if (walking) app.revealed(g) else g.*;
    backdrop(g.theme);

    var picked: [40]bool = @splat(false);
    if (app.trade) |t| picked = t.lots else if (app.selected) |sq| picked[sq] = true;
    var pieces: [max_players]art.Icon = undefined;
    for (&pieces, 0..) |*piece, i| piece.* = app.piece(i);
    const hovered = board_view.draw(&seen, .{ .pieces = pieces, .shown = &app.shown, .picked = picked, .tumble = @max(0, app.roll_left - rest_time) });
    if (hovered) |sq| if (rl.isMouseButtonPressed(.left)) {
        if (app.trade) |*t| {
            if (g.offer == null and g.tradable(sq, t.to)) t.lots[sq] = !t.lots[sq];
        } else app.selected = if (squares[sq].ownable()) sq else null;
    };

    rl.drawRectangleRounded(.init(panel_x - 10, board_view.margin, panel_w + 20, board_view.size), 0.03, 8, rl.getColor(g.theme.board));
    drawPlayers(app, &seen);
    if (!walking) {
        if (g.move_count > 0 and g.phase == .buy and !g.me().bot) app.selected = g.me().pos;
        g.move_count = 0;
        app.move_index = 0;
    }
    const revision = g.log_revision;
    drawActions(app, g, walking);
    if (app.game != null and revision != g.log_revision) {
        app.move_revision = revision;
        if (app.roll_left <= 0) playCues(app, g);
    }
}

fn playCues(app: *App, g: *const Game) void {
    for (g.activitySince(app.move_revision)) |entry| {
        if (entry.move_count == app.move_index) app.music.cashChange(entry.cash_change);
    }
}

fn walkTokens(app: *App, g: *const Game) bool {
    if (app.move_index == g.move_count) return false;
    if (app.timer < step_time) return true;
    app.timer = 0;
    const move = g.moves[app.move_index];
    const shown = &app.shown[g.current];
    shown.* = switch (move.kind) {
        .forward => (shown.* + 1) % 40,
        .backward => (shown.* + 39) % 40,
        .jump => move.square,
    };
    if (shown.* == move.square) {
        app.move_index += 1;
        playCues(app, g);
    }
    return true;
}

fn drawPlayers(app: *const App, g: *const Game) void {
    const auction = g.phase == .auction;
    const active = if (auction) g.auction.bidder else g.current;
    for (g.players[0..g.count], 0..) |p, i| {
        const y: f32 = @floatFromInt(board_view.margin + 12 + i * 40);
        if (i == active) rl.drawRectangleRounded(.init(panel_x, y - 2, panel_w, 38), 0.3, 6, rl.fade(rl.getColor(g.theme.accent), 0.25));
        art.token(i, app.piece(i), .init(panel_x + 22, y + 17), 16);
        ui.textFit(p.name, panel_x + 46, y + 7, 160, 20, ink);
        if (p.bot) art.icon(.robot, .init(panel_x + 224, y + 17), 24);
        if (p.bankrupt) {
            text("Bankrupt", .{}, panel_x + 250, y + 7, 20, ink);
        } else {
            text("{s}{d}", .{ g.theme.currency, p.cash }, panel_x + 250, y + 7, 20, if (p.cash < 0) .red else ink);
            const note = if (auction and g.auction.leader == @as(u8, @intCast(i))) "Leads" else if (auction and g.auction.passed[i]) "Passed" else if (p.jail_turn > 0 and !auction) "In jail" else "";
            text("{s}", .{note}, panel_x + 370, y + 8, 17, ink);
        }
    }
}

const actions_y = 265;

fn drawActions(app: *App, g: *Game, walking: bool) void {
    const cur = g.theme.currency;
    const x = panel_x;
    const half = (panel_w - 10) / 2;

    const third = (panel_w - 20) / 3;
    musicButton(&app.music, x + third + 10, 744, third);
    fullscreenButton(app, x + 2 * (third + 10), 744, third);
    if (styledButton(if (app.confirm_quit) .danger else .neutral, true, x, 744, third, "{s}", .{if (app.confirm_quit) "Really quit?" else "Quit to menu"})) {
        if (app.confirm_quit) {
            app.stopAsking();
            app.game = null;
            return;
        }
        app.confirm_quit = true;
    } else if (!rl.checkCollisionPointRec(rl.getMousePosition(), .init(x, 744, third, 36))) app.confirm_quit = false;

    if (g.phase == .over) {
        ui.textFit("The winner is", x, actions_y, panel_w, 24, ink);
        art.token(g.current, app.piece(g.current), .init(x + 40, actions_y + 80), 38);
        ui.textFit(g.me().name, x + 95, actions_y + 55, panel_w - 100, 48, rl.getColor(g.theme.accent));
        return;
    }
    const bot = g.players[rules.bot.decider(g)].bot;
    if (bot and app.failure != null) return drawFailure(app);
    if (g.phase == .auction and !walking) return drawAuction(app, g, bot);
    if (bot and !walking and app.timer > bot_pause) return playBot(app, g);
    if (g.offer) |t| if (!bot) {
        const sq: u8 = @intCast(std.mem.indexOfScalar(bool, &t.lots, true).?);
        text("{s}, a trade offer for you", .{g.players[t.to].name}, x, actions_y, 24, ink);
        text("{s} pays {s}{d} for {s}", .{ g.me().name, cur, t.cash, g.squareName(sq) }, x, actions_y + 32, 20, ink);
        if (button(true, x, actions_y + 70, half, "Accept", .{})) g.answerOffer(true) else if (button(true, x + half + 10, actions_y + 70, half, "Decline", .{})) g.answerOffer(false);
        return;
    };
    if (app.trade != null and g.offer == null) return drawTrade(app, g);

    const can_act = !bot and !walking;
    if (g.offer) |t| {
        text("{s} is thinking about the trade", .{g.players[t.to].name}, x, actions_y, 26, ink);
    } else text("{s}'s turn", .{g.me().name}, x, actions_y, 26, ink);
    if (can_act) {
        const space = rl.isKeyPressed(.space);
        const y = actions_y + 40;
        if (g.me().cash < 0) {
            text("You owe {s}{d}. Sell, mortgage or trade to pay.", .{ cur, -g.me().cash }, x, y, 18, .red);
            if (button(g.canGoBankrupt(), x, y + 30, half, "Declare bankruptcy", .{})) return g.goBankrupt();
        } else switch (g.phase) {
            .roll => {
                const spot = board_view.roll_button;
                if (styledButton(.primary, true, spot.x, spot.y, board_view.roll_button_width, "Roll dice (Space)", .{}) or space) return app.roll(g);
                if (g.me().jail_turn > 0) {
                    if (button(g.canPayFine(), x, y, half, "Pay {s}{d} fine", .{ cur, rules.jail_fine })) g.payFine();
                    if (button(g.canUseJailCard(), x + half + 10, y, half, "Use jail card", .{})) g.useJailCard();
                }
            },
            .buy => {
                if (styledButton(.primary, g.canBuy(), x, y, half, "Buy for {s}{d}", .{ cur, squares[g.me().pos].price })) return g.buy();
                if (button(true, x + half + 10, y, half, "Put up for auction", .{})) return g.decline();
            },
            .done => if (styledButton(.primary, true, x, y, half, "End turn (Space)", .{}) or space) return g.endTurn(),
            .auction, .over => unreachable,
        }
        if (button(true, x, y + 84, half, "Trade...", .{})) {
            var to = (g.current + 1) % g.count;
            while (g.players[to].bankrupt) to = (to + 1) % g.count;
            app.trade = .{ .to = to };
            app.refused = null;
            return;
        }
    }
    if (app.selected) |sq| drawDeed(g, sq, can_act) else text("Click a property to see its details.", .{}, x, 450, 18, ink);
}

fn drawAuction(app: *App, g: *Game, bot: bool) void {
    const cur = g.theme.currency;
    const x = panel_x;
    const sq = g.me().pos;
    const a = g.auction;
    app.selected = sq;
    drawDeed(g, sq, false);
    if (a.leader) |leader| {
        text("The highest bid is {s}{d}, by {s}.", .{ cur, a.bid, g.players[leader].name }, x, actions_y + 34, 18, ink);
    } else text("Nobody has bid yet. The list price is {s}{d}.", .{ cur, squares[sq].price }, x, actions_y + 34, 18, ink);
    if (bot and app.timer > bot_pause) return playBot(app, g);
    text("{s}, your bid?", .{g.players[a.bidder].name}, x, actions_y, 26, ink);
    if (bot) return;
    const third = (panel_w - 20) / 3;
    for ([_]i32{ rules.min_raise, 50, 100 }, 0..) |raise, i| {
        const amount = a.bid + raise;
        const bx: f32 = x + @as(f32, @floatFromInt(i)) * (third + 10);
        if (button(g.canBid(amount), bx, actions_y + 82, third, "Bid {s}{d}", .{ cur, amount })) {
            app.timer = 0;
            return g.bid(amount);
        }
    }
    if (button(true, x, actions_y + 126, third, "Pass", .{})) {
        app.timer = 0;
        g.pass();
    }
}

/// Plays the computer player's next move, once the model has picked one.
fn playBot(app: *App, g: *Game) void {
    const action = app.decide(g) orelse {
        const thinker = g.players[rules.bot.decider(g)].name;
        text("{s} is thinking...", .{thinker}, panel_x, actions_y, 26, ink);
        return;
    };
    app.timer = 0;
    if (action == .refuse) app.refused = g.offer;
    if (action == .accept) app.trade = null;
    if (action == .roll) app.roll(g) else rules.bot.apply(g, action);
}

fn drawFailure(app: *App) void {
    const half = (panel_w - 10) / 2;
    text("The AI model did not answer", .{}, panel_x, actions_y, 24, ink);
    ui.textWrapped(app.failure.?, panel_x, actions_y + 36, panel_w, 18, .blank);
    if (styledButton(.primary, true, panel_x, actions_y + 100, half, "Try again", .{})) app.failure = null;
    if (button(true, panel_x + half + 10, actions_y + 100, half, "AI settings", .{})) openSettings(app);
}

fn drawDeed(g: *Game, sq: u8, can_act: bool) void {
    const s = squares[sq];
    const lot = g.lots[sq];
    const cur = g.theme.currency;
    const x = panel_x;
    const top = 440;
    const half = (panel_w - 10) / 2;

    rl.drawRectangleRec(.init(x, top, panel_w, 36), if (s.kind == .street) ui.group_colors[s.group] else .light_gray);
    rl.drawRectangleRec(.init(x + 4, top + 4, panel_w - 8, 28), .white);
    ui.textFit(g.squareName(sq), x + 12, top + 7, 220, 22, ink);
    if (lot.owner) |o| {
        text("{s}{s}", .{ g.players[o].name, if (lot.mortgaged) ", mortgaged" else "" }, x + 250, top + 9, 18, ink);
    } else text("Price {s}{d}", .{ cur, s.price }, x + 250, top + 9, 18, ink);

    switch (s.kind) {
        .street => {
            const labels = [_][]const u8{ "Rent, no houses", "With 1 house", "With 2 houses", "With 3 houses", "With 4 houses", "With a hotel" };
            for (s.rent, labels, 0..) |amount, label, i| {
                const y: f32 = @floatFromInt(top + 44 + i * 22);
                text("{s}", .{label}, x + 12, y, 17, ink);
                text("{s}{d}", .{ cur, amount }, x + 160, y, 17, ink);
            }
            cityscape.draw(g.theme, s.index, .init(x + 250, top + 44, panel_w - 250, 146));
            ui.textFit("The full colour group doubles the first rent.", x + 12, top + 178, 230, 13, ink);
        },
        .station => text("Rent is {s}25, doubled for each further station owned.", .{cur}, x + 12, top + 46, 17, ink),
        else => text("Rent is 4x the dice, or 10x with both utilities.", .{}, x + 12, top + 46, 17, ink),
    }

    if (!can_act or lot.owner != g.current) return;
    if (s.kind == .street) {
        if (button(g.canBuild(sq), x, top + 200, half, "Build ({s}{d})", .{ cur, s.house_cost })) g.build(sq);
        if (button(g.canSell(sq), x + half + 10, top + 200, half, "Sell building ({s}{d})", .{ cur, @divExact(s.house_cost, 2) })) g.sell(sq);
    }
    if (lot.mortgaged) {
        if (button(g.canRedeem(sq), x, top + 244, half, "Pay off ({s}{d})", .{ cur, Game.redeemCost(sq) })) g.redeem(sq);
    } else if (button(g.canMortgage(sq), x, top + 244, half, "Mortgage ({s}{d})", .{ cur, @divExact(s.price, 2) })) g.mortgage(sq);
}

fn drawTrade(app: *App, g: *Game) void {
    const t = &app.trade.?;
    const cur = g.theme.currency;
    const x = panel_x;
    const half = (panel_w - 10) / 2;

    text("Trade", .{}, x, actions_y, 26, ink);
    if (button(true, x + half + 10, actions_y - 4, half, "With {s} (change)", .{g.players[t.to].name})) {
        var to = (t.to + 1) % g.count;
        while (to == g.current or g.players[to].bankrupt) to = (to + 1) % g.count;
        t.* = .{ .to = to };
    }
    text("Click properties on the board to add or remove them.", .{}, x, actions_y + 40, 17, ink);

    var y: [2]f32 = .{ actions_y + 92, actions_y + 92 };
    text("{s} gives", .{g.me().name}, x, actions_y + 66, 19, ink);
    text("{s} gives", .{g.players[t.to].name}, x + half + 10, actions_y + 66, 19, ink);
    for (t.lots, 0..) |selected, sq| if (selected) {
        const side: usize = @intFromBool(g.lots[sq].owner == t.to);
        text("{s}", .{g.squareName(@intCast(sq))}, if (side == 0) x else x + half + 10, y[side], 15, ink);
        y[side] += 17;
    };
    if (t.cash != 0) {
        const side: usize = @intFromBool(t.cash < 0);
        text("{s}{d}", .{ cur, @abs(t.cash) }, if (side == 0) x else x + half + 10, y[side], 17, ink);
    }

    text("Cash", .{}, x, 610, 19, ink);
    for ([_]i32{ -100, -10, 10, 100 }, 0..) |step, i| {
        const bx: f32 = x + 60 + @as(f32, @floatFromInt(i)) * 90;
        if (button(true, bx, 602, 80, "{s}{d}", .{ if (step > 0) "+" else "", step })) t.cash += step;
    }

    const ok = g.canTrade(t.*);
    if (g.players[t.to].bot) {
        const refused = if (app.refused) |old| std.meta.eql(old, t.*) else false;
        if (refused) text("{s} refused this deal. Change it to ask again.", .{g.players[t.to].name}, x, 654, 18, ink);
        if (button(ok and !refused, x, 686, half, "Propose trade", .{})) {
            g.offer = t.*;
            app.timer = 0;
            return;
        }
    } else {
        text("{s} must agree before you press the button.", .{g.players[t.to].name}, x, 654, 18, ink);
        if (button(ok, x, 686, half, "Both agree", .{})) {
            g.trade(t.*);
            app.trade = null;
            return;
        }
    }
    if (button(true, x + half + 10, 686, half, "Cancel", .{})) app.trade = null;
}

test {
    _ = systemone;
    _ = @import("settings.zig");
    _ = cityscape;
    _ = window;
    _ = @import("music.zig");
}

test "every city appears once and fits in its continent row" {
    for (city_rows) |row| {
        var count: usize = 0;
        for (themes) |theme| {
            if (theme.style.continent == row.continent) count += 1;
        }
        try std.testing.expect(count > 0 and count <= city_columns);
    }
    for (themes) |theme| {
        var count: usize = 0;
        for (city_rows) |row| {
            if (theme.style.continent == row.continent) count += 1;
        }
        try std.testing.expectEqual(1, count);
    }
}

test "looking for models never sends a token to another server" {
    var app: App = .{ .client = .{ .io = std.testing.io, .gpa = std.testing.allocator } };
    defer app.client.cancel();
    const s = &app.settings;
    for ([_][]const u8{ "first", "second" }, [_][]const u8{ "http://127.0.0.1:1", "http://127.0.0.1:2" }) |token, url| {
        @memcpy(s.url[0..url.len], url);
        s.url[url.len] = 0;
        findModels(&app);
        try std.testing.expectEqualStrings("", s.getToken());
        @memcpy(s.token[0..token.len], token);
        findModels(&app);
        try std.testing.expectEqualStrings(token, s.getToken());
    }
}

test "cash and activity wait for the dice and the piece" {
    var app: App = .{};
    app.start(0);
    const g = &app.game.?;
    g.me().pos = 39;
    app.move_revision = g.log_revision;
    app.roll(g);
    const latest = g.log[g.log.len - 1].len;
    try std.testing.expect(g.me().cash >= 1500 + rules.salary - 200);
    var seen = app.revealed(g);
    try std.testing.expectEqual(1500, seen.me().cash);
    try std.testing.expectEqual(0, seen.log[seen.log.len - 1].len);
    app.roll_left = 0;
    app.move_index = 1;
    seen = app.revealed(g);
    try std.testing.expectEqual(1500 + rules.salary, seen.me().cash);
    app.move_index = g.move_count;
    try std.testing.expectEqual(latest, app.revealed(g).log[g.log.len - 1].len);
}

test "token walks to the landed square before following a backward card" {
    var app: App = .{};
    app.start(0);
    const g = &app.game.?;
    app.shown[0] = 34;
    g.moves[0] = .{ .square = 36, .kind = .forward };
    g.moves[1] = .{ .square = 33, .kind = .backward };
    g.move_count = 2;
    for ([_]u8{ 35, 36, 35, 34, 33 }) |square| {
        app.timer = 1;
        try std.testing.expect(walkTokens(&app, g));
        try std.testing.expectEqual(square, app.shown[0]);
    }
    try std.testing.expect(!walkTokens(&app, g));
}

test "a forward card walks through Start rather than stepping backward" {
    var app: App = .{};
    app.start(0);
    const g = &app.game.?;
    app.shown[0] = 39;
    g.moves[0] = .{ .square = 0, .kind = .forward };
    g.moves[1] = .{ .square = 38, .kind = .forward };
    g.move_count = 2;
    for (0..39) |i| {
        app.timer = 1;
        try std.testing.expect(walkTokens(&app, g));
        try std.testing.expectEqual(i, app.shown[0]);
    }
    try std.testing.expect(!walkTokens(&app, g));
}

test "changing a piece skips the ones already taken" {
    var app: App = .{};
    app.nextPiece(0);
    try std.testing.expectEqual(6, app.pieces[0]);
    app.pieces[1] = 11;
    app.nextPiece(1);
    try std.testing.expectEqual(0, app.pieces[1]);
}

test "blank names fall back to the seat number" {
    var app: App = .{};
    app.names[0][0..2].* = "  ".*;
    app.names[1][0..4].* = "Kha ".*;
    try std.testing.expectEqualStrings("Player 1", app.name(0));
    try std.testing.expectEqualStrings("Kha", app.name(1));
}
