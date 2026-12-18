// The preferences pages on macOS: Cocoa views built in code (the Windows ones are dialog resources). Like every
// foobar2000 page on macOS there is no Apply button: a change is stored as soon as it is made.
#include "stdafx.h"

#include <algorithm>
#include <functional>
#include <vector>

#import <Cocoa/Cocoa.h>

#include "config.h"
#include "core.h"

namespace {

using namespace upc_cfg;

constexpr CGFloat page_width = 560;

enum class page { main, records, maintenance, lastfm, listenbrainz };

constexpr int mode_count = 3; // upc::count_mode: percent, seconds, track end

NSString* ns(const char* utf8) { return [NSString stringWithUTF8String:utf8]; }

NSTextField* make_label(NSString* text, bool small, bool wrap) {
    NSTextField* label = [[NSTextField alloc] initWithFrame:NSZeroRect];
    label.stringValue = text;
    label.editable = NO;
    label.selectable = NO;
    label.bezeled = NO;
    label.drawsBackground = NO;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    if (small) {
        label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        label.textColor = [NSColor secondaryLabelColor];
    }
    if (wrap) {
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.usesSingleLineMode = NO;
        label.preferredMaxLayoutWidth = page_width - 40;
    }
    return label;
}

} // namespace

@interface UPCPrefsController : NSViewController <NSTextFieldDelegate> {
    page _page;
    NSStackView* _stack;
    // Index = the tag of the control that calls it.
    std::vector<std::function<void(NSControl*)>> _on_change;
    std::vector<std::function<void(NSControl*)>> _on_end_edit;
    std::vector<std::function<void()>> _refresh; // control <- stored value
    NSTextField* _restart_note;
    NSTextField* _signed_in;
    NSArray<NSButton*>* _mode_radios;
}
- (instancetype)initWithPage:(page)which;
@end

@implementation UPCPrefsController

- (instancetype)initWithPage:(page)which {
    self = [super initWithNibName:nil bundle:nil];
    if (self) _page = which;
    return self;
}

- (void)loadView {
    NSView* root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, page_width, 400)];
    _stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _stack.alignment = NSLayoutAttributeLeading;
    _stack.spacing = 8;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [_stack.topAnchor constraintEqualToAnchor:root.topAnchor constant:16],
        [_stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [_stack.trailingAnchor constraintLessThanOrEqualToAnchor:root.trailingAnchor constant:-20],
        [_stack.bottomAnchor constraintLessThanOrEqualToAnchor:root.bottomAnchor constant:-16],
        [root.widthAnchor constraintGreaterThanOrEqualToConstant:page_width],
    ]];
    self.view = root;

    switch (_page) {
    case page::main: [self buildMain]; break;
    case page::records: [self buildRecords]; break;
    case page::maintenance: [self buildMaintenance]; break;
    case page::lastfm: [self buildLastfm]; break;
    case page::listenbrainz: [self buildListenbrainz]; break;
    }
    [self refreshAll];
}

// ---- building blocks ----

- (NSInteger)addHandler:(std::function<void(NSControl*)>)change end:(std::function<void(NSControl*)>)end {
    _on_change.push_back(change);
    _on_end_edit.push_back(end);
    return static_cast<NSInteger>(_on_change.size() - 1);
}

- (void)addRow:(NSView*)view { [_stack addArrangedSubview:view]; }

- (void)addHeading:(const char*)text {
    NSTextField* label = make_label(ns(text), false, true);
    label.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    [self addRow:label];
}

- (void)addNote:(const char*)text {
    [self addRow:make_label(ns(text), true, true)];
}

- (NSTextField*)newField:(CGFloat)width secure:(bool)secure {
    NSTextField* field = secure ? [[NSSecureTextField alloc] initWithFrame:NSZeroRect]
                                : [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.delegate = self;
    [field.widthAnchor constraintEqualToConstant:width].active = YES;
    return field;
}

- (NSStackView*)newLine:(NSArray<NSView*>*)views {
    NSStackView* line = [NSStackView stackViewWithViews:views];
    line.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    line.alignment = NSLayoutAttributeCenterY;
    line.spacing = 6;
    return line;
}

- (NSButton*)newCheckbox:(const char*)title var:(cfg_bool&)var {
    NSButton* box = [NSButton checkboxWithTitle:ns(title) target:self action:@selector(controlChanged:)];
    cfg_bool* v = &var;
    __weak UPCPrefsController* weak = self; // the handlers live in self: no strong self inside them
    box.tag = [self addHandler:[weak, v](NSControl* c) {
        v->set(static_cast<NSButton*>(c).state == NSControlStateValueOn);
        [weak updateRestartNote];
    } end:nullptr];
    _refresh.push_back([box, v] { box.state = v->get() ? NSControlStateValueOn : NSControlStateValueOff; });
    return box;
}

- (void)addCheckbox:(const char*)title var:(cfg_bool&)var { [self addRow:[self newCheckbox:title var:var]]; }

// A note under a checkbox, indented to line up with its text.
- (void)addIndentedNote:(const char*)text {
    NSTextField* label = make_label(ns(text), true, true);
    label.preferredMaxLayoutWidth = page_width - 60;
    NSStackView* line = [self newLine:@[ [self spacer:18], label ]];
    line.alignment = NSLayoutAttributeTop;
    [self addRow:line];
}

- (NSView*)spacer:(CGFloat)width {
    NSView* gap = [[NSView alloc] initWithFrame:NSZeroRect];
    gap.translatesAutoresizingMaskIntoConstraints = NO;
    [gap.widthAnchor constraintEqualToConstant:width].active = YES;
    return gap;
}

- (NSTextField*)newTextSetting:(cfg_string&)var def:(const char*)def width:(CGFloat)width secure:(bool)secure {
    NSTextField* field = [self newField:width secure:secure];
    cfg_string* v = &var;
    __weak UPCPrefsController* weak = self;
    field.tag = [self addHandler:[weak, v](NSControl* c) {
        v->set(c.stringValue.UTF8String);
        [weak updateRestartNote];
    } end:[v, def](NSControl* c) { // a blank record key would give every track the same record
        if (def && def[0] && [c.stringValue length] == 0) {
            v->set(def);
            c.stringValue = ns(def);
        }
    }];
    _refresh.push_back([field, v] { field.stringValue = ns(v->get().c_str()); });
    return field;
}

- (void)addText:(const char*)label var:(cfg_string&)var def:(const char*)def width:(CGFloat)width secure:(bool)secure {
    NSTextField* field = [self newTextSetting:var def:def width:width secure:secure];
    [self addRow:[self newLine:@[ make_label(ns(label), false, false), field ]]];
}

- (NSTextField*)newNumberSetting:(cfg_int&)var def:(int)def min:(int)lo max:(int)hi {
    NSTextField* field = [self newField:64 secure:false];
    cfg_int* v = &var;
    // An empty or unreadable box is left alone while typing; leaving it fixes it (default / nearest limit).
    field.tag = [self addHandler:[v, lo, hi](NSControl* c) {
        NSString* text = [c.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSScanner* scan = [NSScanner scannerWithString:text];
        long long n = 0;
        if (text.length && [scan scanLongLong:&n] && scan.atEnd)
            v->set(std::clamp<long long>(n, lo, hi));
    } end:[v, def, lo, hi](NSControl* c) {
        NSString* text = [c.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSScanner* scan = [NSScanner scannerWithString:text];
        long long n = 0;
        const bool ok = text.length && [scan scanLongLong:&n] && scan.atEnd;
        v->set(ok ? std::clamp<long long>(n, lo, hi) : def);
        c.stringValue = [NSString stringWithFormat:@"%lld", static_cast<long long>(v->get())];
    }];
    _refresh.push_back([field, v] { field.stringValue = [NSString stringWithFormat:@"%lld", static_cast<long long>(v->get())]; });
    return field;
}

- (void)addNumberLine:(NSArray<NSView*>*)views { [self addRow:[self newLine:views]]; }

// ---- pages ----

- (void)buildMain {
    [self addHeading:"Counting"];
    NSArray* names = @[ @"", @"", @"the track's end" ];
    NSTextField* percent = [self newNumberSetting:count_percent def:default_count_percent min:1 max:100];
    NSTextField* seconds = [self newNumberSetting:count_seconds def:default_count_seconds min:1 max:86400];
    NSMutableArray<NSButton*>* radios = [NSMutableArray array];
    for (int i = 0; i < mode_count; ++i) {
        NSButton* radio = [NSButton radioButtonWithTitle:names[i] target:self action:@selector(modeChanged:)];
        radio.tag = i;
        [radios addObject:radio];
    }
    _mode_radios = radios;
    [self addNumberLine:@[
        make_label(@"Count a play after:", false, false), radios[0], percent, make_label(@"% of the track", false, false),
        radios[1], seconds, make_label(@"seconds", false, false), radios[2],
    ]];
    _refresh.push_back([radios] {
        const int mode = static_cast<int>(count_mode.get());
        for (int i = 0; i < mode_count; ++i) radios[i].state = i == mode ? NSControlStateValueOn : NSControlStateValueOff;
    });
    [self addNote:"Seconds: or the whole track if it's shorter. Streams and tracks of unknown length: 60 seconds."];
    [self addCheckbox:"Ignore tracks outside of library (never count or rate them)" var:ignore_outside];
    [self addCheckbox:"Log play counting details to the console" var:debug];
    [self addCheckbox:"Log every playback event foobar2000 sends (new track, stop, seek, edited, stream track info)" var:log_events];
    [self addCheckbox:"Count skips: a track you stop or change after at least a second, before it counts as played" var:count_skips];
    [self addIndentedNote:"Shown by %upc_skipcount%, %upc_last_skipped% and %upc_last_skipped_ts%. A track that plays to its end is no skip."];
}

- (void)buildRecords {
    [self addHeading:"Records and fields (take effect after restart)"];
    [self addRow:make_label(@"Record key (tracks with the same key share one record):", false, false)];
    [self addRow:[self newTextSetting:key def:default_key width:page_width - 40 secure:false]];
    [self addNote:"After a change, you're offered to move your data to the new keys at the next start."];
    [self addCheckbox:"Ignore upper/lower case in the key (\"Of The\" and \"of the\" share one record)" var:ignore_case];
    [self addRow:[self newLine:@[
        make_label(@"Field prefix:", false, false), [self newTextSetting:prefix def:default_prefix width:90 secure:false],
        make_label(@"e.g. upc_ gives %upc_playcount%, 2003_ gives %2003_playcount%", true, false),
    ]]];
    [self addCheckbox:"Also provide foo_playcount fields:" var:legacy_names];
    [self addIndentedNote:"%play_count% %first_played% %last_played% %added% %rating%\nDon't enable this while foo_playcount is installed."];
    [self addCheckbox:"Also provide Enhanced Playback Statistics fields:" var:enhanced_names];
    [self addIndentedNote:"%played_times% %played_times_js% %first_played_enhanced% %last_played_enhanced% %added_enhanced%\nDon't enable this while Enhanced Playback Statistics is installed."];
    [self addCheckbox:"Also provide Last.fm Playcount Sync fields:" var:lfm_names];
    [self addIndentedNote:"%lfm_playcount% %lfm_first_played% %lfm_last_played% %lfm_loved%, with _ts and _ago\nDon't enable this while Last.fm Playcount Sync is installed."];
    _restart_note = make_label(@"Restart foobar2000 for these changes to take effect.", false, false);
    _restart_note.textColor = [NSColor systemOrangeColor];
    [self addRow:_restart_note];

    [self addHeading:"When tags are edited"];
    [self addCheckbox:"Move the track's plays, dates and rating to its new tags" var:follow_edits];
    [self addIndentedNote:"Off: an edit that changes the key makes it a new song, the old record stays as it was."];

    [self addHeading:"Play count fields"];
    [self addCheckbox:"Show the Last.fm or ListenBrainz play count instead of the local one when it is higher" var:lastfm_feeds];
    [self addIndentedNote:"On: the standard play count shows the Last.fm or ListenBrainz count when higher than the local one, and first / last played the earliest / latest of all. Only fields change, never your records. Off: local plays only. The lastfm_ and listenbrainz_ fields always show their own source."];
}

- (void)buildMaintenance {
    [self addHeading:"Cleanup (manual: Library > Ultimate Playcount > Clean database)"];
    [self addNumberLine:@[
        [self newCheckbox:"Automatically remove records of deleted files after" var:auto_clean],
        [self newNumberSetting:auto_clean_days def:365 min:1 max:100000], make_label(@"days", false, false),
    ]];
    [self addIndentedNote:"Never rated or loved ones; skipped when the drive is offline. A backup is made first."];
    [self addHeading:"Backups (folder ultimate_playcount_backups in the profile)"];
    [self addNumberLine:@[
        [self newCheckbox:"Back up automatically at startup, every" var:auto_backup],
        [self newNumberSetting:auto_backup_days def:1 min:1 max:365], make_label(@"days", false, false),
    ]];
    [self addNumberLine:@[
        make_label(@"Keep at most", false, false), [self newNumberSetting:backup_keep def:10 min:1 max:1000],
        make_label(@"copies of each kind (automatic, before import, before cleanup...)", false, false),
    ]];
}

- (void)buildLastfm {
    [self addHeading:"Last.fm numbers (asked for track by track)"];
    [self addText:"User name:" var:lastfm_user def:"" width:200 secure:false];
    [self addText:"API key:" var:lastfm_key def:"" width:300 secure:false];
    [self addText:"Shared secret:" var:lastfm_secret def:"" width:300 secure:true];
    NSButton* sign_in = [NSButton buttonWithTitle:@"Sign in to Last.fm..." target:self action:@selector(signIn:)];
    _signed_in = make_label(@"", true, false);
    [self addRow:[self newLine:@[ sign_in, _signed_in ]]];
    [self addNote:"A free key: last.fm/api/account/create. Reading needs only the user name and key. To send Love / Unlove, add the key's shared secret and sign in once (your browser asks you to allow access). Kept in foobar2000's settings."];
    [self addCheckbox:"Ask Last.fm about a track when it starts playing" var:lastfm_update];
    [self addCheckbox:"Ask again half a minute after it ends, once the scrobble has arrived" var:lastfm_on_end];
    [self addCheckbox:"Ask about all tracks slowly in the background (one every 10 seconds)" var:lastfm_background];
    [self addCheckbox:"Compare the album field: count only scrobbles from the track's album" var:lastfm_compare_album];
    [self addNumberLine:@[
        make_label(@"Console summary after every", false, false),
        [self newNumberSetting:lastfm_summary_every def:50 min:1 max:100000], make_label(@"tracks looked up", false, false),
    ]];
    __weak UPCPrefsController* weak = self;
    _refresh.push_back([weak] { [weak showSignedIn]; });
}

- (void)buildListenbrainz {
    [self addHeading:"ListenBrainz listens and loved tracks"];
    [self addText:"User name:" var:listenbrainz_user def:"" width:200 secure:false];
    [self addText:"User token:" var:listenbrainz_token def:"" width:300 secure:true];
    [self addNote:"Only needed to send Love / Unlove (listenbrainz.org/settings). Kept in foobar2000's settings. Reading needs the user name only."];
    [self addCheckbox:"Fetch new listens and loved tracks by itself (after each track and every 10 minutes)" var:listenbrainz_auto];
    [self addNote:"ListenBrainz has no per-track number to ask for, so the whole history is downloaded once and counted per track here. Library > Ultimate Playcount has the manual commands."];
}

// ---- behaviour ----

- (void)refreshAll {
    for (auto& f : _refresh) f();
    [self updateRestartNote];
}

- (void)updateRestartNote {
    if (!_restart_note) return;
    const bool changed = key.get() != startup.key || prefix.get() != startup.prefix ||
                         legacy_names.get() != startup.legacy_names || enhanced_names.get() != startup.enhanced_names ||
                         lfm_names.get() != startup.lfm_names || ignore_case.get() != startup.ignore_case;
    _restart_note.hidden = !changed;
}

- (void)showSignedIn {
    _signed_in.stringValue = lastfm_session.get().is_empty() ? @"Not signed in: Love / Unlove stay off Last.fm."
                                                              : @"Signed in: Love / Unlove are sent to Last.fm too.";
}

- (void)controlChanged:(id)sender {
    const NSInteger tag = [sender tag];
    if (tag >= 0 && tag < static_cast<NSInteger>(_on_change.size()) && _on_change[tag]) _on_change[tag](sender);
}

- (void)modeChanged:(NSButton*)sender {
    // Radio buttons that are not in one container are not grouped by AppKit: tick the clicked one here.
    for (int i = 0; i < mode_count; ++i) _mode_radios[i].state = i == sender.tag ? NSControlStateValueOn : NSControlStateValueOff;
    count_mode.set(sender.tag);
}

- (void)signIn:(id)sender {
    // Stores the key and secret too when it works, so the boxes and the settings agree.
    upc_fb::lastfm_sign_in(core_api::get_main_window(), lastfm_key.get().c_str(), lastfm_secret.get().c_str());
    [self refreshAll];
}

- (void)controlTextDidChange:(NSNotification*)note {
    [self controlChanged:note.object];
}

- (void)controlTextDidEndEditing:(NSNotification*)note {
    NSControl* control = note.object;
    const NSInteger tag = control.tag;
    if (tag >= 0 && tag < static_cast<NSInteger>(_on_end_edit.size()) && _on_end_edit[tag]) _on_end_edit[tag](control);
    [self updateRestartNote];
}

@end

namespace {

constexpr GUID guid_page_main = {0xf3a1c2d4, 0x6b7e, 0x4c58, {0x9a, 0x0b, 0x1e, 0x2f, 0x3a, 0x4b, 0x5c, 0x6d}};

// The same pages, names and GUIDs as on Windows, so settings and keyboard layouts mean the same everywhere.
template <page Which> class mac_page : public preferences_page_v3 {
public:
    service_ptr instantiate() override {
        return fb2k::wrapNSObject([[UPCPrefsController alloc] initWithPage:Which]);
    }
    const char* get_name() override {
        switch (Which) {
        case page::main: return "Ultimate Playcount";
        case page::records: return "Records and fields";
        case page::maintenance: return "Cleanup and backups";
        case page::lastfm: return "Last.fm";
        default: return "ListenBrainz";
        }
    }
    GUID get_guid() override {
        switch (Which) {
        case page::main: return guid_page_main;
        case page::records: return {0x7ce0ea6a, 0x66bc, 0x4826, {0x97, 0x92, 0x04, 0x6c, 0x80, 0x9b, 0x91, 0xde}};
        case page::maintenance: return {0x92374f2c, 0xc22c, 0x4985, {0xb2, 0xca, 0xba, 0x0a, 0x35, 0x0f, 0xdd, 0xcc}};
        case page::lastfm: return {0x3d8f1b64, 0xe7a2, 0x4c09, {0x95, 0x1b, 0x6a, 0x72, 0xd0, 0x4e, 0x38, 0xc5}};
        default: return {0xd5a07c38, 0x1f92, 0x4e6b, {0xa4, 0x17, 0x8b, 0x30, 0xe9, 0x6d, 0x52, 0xc1}};
        }
    }
    GUID get_parent_guid() override { return Which == page::main ? guid_tools : guid_page_main; }
};

preferences_page_factory_t<mac_page<page::main>> g_page_main;
preferences_page_factory_t<mac_page<page::records>> g_page_records;
preferences_page_factory_t<mac_page<page::maintenance>> g_page_maintenance;
preferences_page_factory_t<mac_page<page::lastfm>> g_page_lastfm;
preferences_page_factory_t<mac_page<page::listenbrainz>> g_page_listenbrainz;

} // namespace
