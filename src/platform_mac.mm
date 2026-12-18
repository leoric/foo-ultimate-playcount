// macOS counterparts of the small platform helpers declared in core.h.
#include "stdafx.h"

#import <Cocoa/Cocoa.h>

#include "core.h"

namespace upc_fb {

void open_url(const char* url) {
    NSString* text = [NSString stringWithUTF8String:url];
    NSURL* target = text ? [NSURL URLWithString:text] : nil;
    if (target) [[NSWorkspace sharedWorkspace] openURL:target];
}

} // namespace upc_fb
