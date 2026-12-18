// Clean database: the list of records on macOS, a modal window with a table and a tick box per record.
#include "stdafx.h"

#include <vector>

#import <Cocoa/Cocoa.h>

#include "cleanup_ui.h"
#include "time_format.h"

using upc_fb::candidate;

@interface UPCCleanup : NSObject <NSTableViewDataSource> {
    std::vector<candidate>* _items;
    NSTableView* _table;
}
- (instancetype)initWithItems:(std::vector<candidate>*)items;
- (BOOL)runWithSummary:(NSString*)summary;
@end

@implementation UPCCleanup

- (instancetype)initWithItems:(std::vector<candidate>*)items {
    self = [super init];
    if (self) _items = items;
    return self;
}

static bool has_value(const upc::record& r) { return r.playcount || r.rating || r.loved; }

static NSTextField* label(NSString* text, NSRect frame) {
    NSTextField* field = [[NSTextField alloc] initWithFrame:frame];
    field.stringValue = text;
    field.editable = NO;
    field.selectable = NO;
    field.bezeled = NO;
    field.drawsBackground = NO;
    field.lineBreakMode = NSLineBreakByWordWrapping;
    field.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    return field;
}

- (NSButton*)button:(NSString*)title frame:(NSRect)frame action:(SEL)action {
    NSButton* b = [[NSButton alloc] initWithFrame:frame];
    b.title = title;
    b.bezelStyle = NSBezelStyleRounded;
    b.target = self;
    b.action = action;
    return b;
}

- (BOOL)runWithSummary:(NSString*)summary {
    const CGFloat width = 820, height = 480;
    NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"Clean database - Ultimate Playcount";
    window.releasedWhenClosed = NO;
    NSView* content = window.contentView;

    [content addSubview:label(summary, NSMakeRect(16, height - 50, width - 32, 36))];
    [content addSubview:label(@"Ticked = keep as it is. Unticked \"tags changed\" records are merged into the current "
                              @"track (plays added up); unticked \"no track\" records are removed. A backup is made first.",
                              NSMakeRect(16, height - 90, width - 32, 36))];

    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(16, 48, width - 32, height - 150)];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.borderType = NSBezelBorder;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _table = [[NSTableView alloc] initWithFrame:scroll.bounds];
    const struct {
        NSString* ident;
        NSString* title;
        CGFloat width;
    } cols[] = {{@"keep", @"Keep", 44},        {@"what", @"What", 90},    {@"artist", @"Artist", 130},
                {@"title", @"Title", 160},     {@"album", @"Album", 130}, {@"plays", @"Plays", 45},
                {@"rating", @"Rating", 50},    {@"last", @"Last played", 120}, {@"file", @"File", 70},
                {@"path", @"Path", 320}};
    for (const auto& c : cols) {
        NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:c.ident];
        column.title = c.title;
        column.width = c.width;
        if ([c.ident isEqualToString:@"keep"]) {
            NSButtonCell* cell = [[NSButtonCell alloc] init];
            [cell setButtonType:NSButtonTypeSwitch];
            cell.title = @"";
            cell.imagePosition = NSImageOnly;
            column.dataCell = cell;
        } else {
            column.editable = NO;
        }
        [_table addTableColumn:column];
    }
    _table.dataSource = self;
    _table.allowsMultipleSelection = YES;
    scroll.documentView = _table;
    [content addSubview:scroll];

    const CGFloat y = 12;
    NSButton* rated = [self button:@"Keep all with plays or ratings" frame:NSMakeRect(16, y, 200, 28) action:@selector(keepRated:)];
    NSButton* all = [self button:@"Keep all" frame:NSMakeRect(222, y, 80, 28) action:@selector(keepAll:)];
    NSButton* none = [self button:@"Keep none" frame:NSMakeRect(308, y, 90, 28) action:@selector(keepNone:)];
    NSButton* cancel = [self button:@"Cancel" frame:NSMakeRect(width - 190, y, 80, 28) action:@selector(cancel:)];
    NSButton* apply = [self button:@"Apply" frame:NSMakeRect(width - 104, y, 88, 28) action:@selector(apply:)];
    apply.keyEquivalent = @"\r";
    cancel.keyEquivalent = @"\033";
    for (NSButton* b in @[ rated, all, none ]) b.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    for (NSButton* b in @[ cancel, apply ]) b.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    for (NSButton* b in @[ rated, all, none, cancel, apply ]) [content addSubview:b];

    [window center];
    const NSModalResponse response = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    _table = nil;
    return response == NSModalResponseOK;
}

// mode: 0 = keep the ones with plays or ratings, 1 = keep all, 2 = keep none.
- (void)setKeep:(int)mode {
    for (auto& c : *_items) c.keep = mode == 1 || (mode == 0 && has_value(c.rec));
    [_table reloadData];
}
- (void)keepRated:(id)sender { [self setKeep:0]; }
- (void)keepAll:(id)sender { [self setKeep:1]; }
- (void)keepNone:(id)sender { [self setKeep:2]; }
- (void)apply:(id)sender { [NSApp stopModalWithCode:NSModalResponseOK]; }
- (void)cancel:(id)sender { [NSApp stopModalWithCode:NSModalResponseCancel]; }

- (NSInteger)numberOfRowsInTableView:(NSTableView*)table { return static_cast<NSInteger>(_items->size()); }

- (id)tableView:(NSTableView*)table objectValueForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    const candidate& c = (*_items)[static_cast<size_t>(row)];
    NSString* ident = column.identifier;
    auto text = [](const std::string& s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; };
    if ([ident isEqualToString:@"keep"]) return @(c.keep);
    if ([ident isEqualToString:@"what"]) return c.target.empty() ? @"No track" : @"Tags changed";
    if ([ident isEqualToString:@"artist"]) return text(c.rec.artist);
    if ([ident isEqualToString:@"title"]) return text(c.rec.title);
    if ([ident isEqualToString:@"album"]) return text(c.rec.album);
    if ([ident isEqualToString:@"plays"]) return [NSString stringWithFormat:@"%u", c.rec.playcount];
    if ([ident isEqualToString:@"rating"]) return c.rec.rating ? [NSString stringWithFormat:@"%u", c.rec.rating] : @"";
    if ([ident isEqualToString:@"last"]) return c.rec.last_played ? text(upc::format_date(c.rec.last_played)) : @"";
    if ([ident isEqualToString:@"file"]) return c.on_disk ? @"On disk" : @"Missing";
    return text(c.rec.path);
}

- (void)tableView:(NSTableView*)table setObjectValue:(id)value forTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    if ([column.identifier isEqualToString:@"keep"]) (*_items)[static_cast<size_t>(row)].keep = [value boolValue];
}

@end

namespace upc_fb {

bool show_cleanup_dialog(std::vector<candidate>& items, const std::string& summary) {
    UPCCleanup* dialog = [[UPCCleanup alloc] initWithItems:&items];
    return [dialog runWithSummary:[NSString stringWithUTF8String:summary.c_str()] ?: @""];
}

} // namespace upc_fb
