#pragma once
// What the Clean database command shares between its logic (cleanup.cpp) and the window that lists the records
// (cleanup.cpp on Windows, cleanup_mac.mm on macOS).
#include <string>
#include <vector>

#include "store.h"

namespace upc_fb {

struct candidate {
    std::string key;
    upc::record rec;
    std::string target; // current key of the same file (tags changed); empty = no track at all
    bool on_disk = false;
    bool keep = false;
};

// Lists the records with a tick box each (ticked = keep) and the summary on top. True when the user chose Apply;
// `keep` of every item then holds its tick.
bool show_cleanup_dialog(std::vector<candidate>& items, const std::string& summary);

} // namespace upc_fb
