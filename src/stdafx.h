#pragma once

#ifdef _WIN32
#include <helpers/foobar2000+atl.h>
#else
// macOS: the plain SDK, no ATL / WTL.
#include <SDK/foobar2000-all.h>
#include <SDK/messageBox.h>
#endif

#include <string>
#include <vector>
