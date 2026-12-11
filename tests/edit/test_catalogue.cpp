// The catalogue's C++ table compiled and linked against the firmware (spec-v2 §4.1, E40): every param ID, every
// menu-item global and its class must exist, so a pin that renames one fails the build. Prints the table, one entry
// per line (`<kind>\t<name>\t<param id>`), for tests/edit/test_catalogue.py to hold against
// catalogue/sound-menu.json.

#define CATALOGUE_DECLARATIONS
#include "edit/catalogue.g.inc"
#undef CATALOGUE_DECLARATIONS

#include "definitions_cxx.hpp"
#include "modulation/params/param.h"

#include <cstdint>
#include <cstdio>
#include <iterator>
#include <string_view>

namespace {

struct Entry {
	const char* kind;
	const char* name;
	int32_t param;
	const void* item;
	bool read_only;
	int64_t min; // the stored value's range (params and cable rows; 0, 0 for the menu route)
	int64_t max;
};

struct CableDestinationEntry {
	const char* name;
	int32_t param;
	const char* patch_cable_name;
	uint32_t sources;
};

#define CATALOGUE_ROUTE_MENU "menu"
#define CATALOGUE_ROUTE_LOOP_POINT "loop_point"
#define CATALOGUE_ROUTE_SAMPLE_FILE "sample_file"
#define CATALOGUE_ROUTE_DX7 "dx7"
#define CATALOGUE_SOURCE_BIT(s) (1u << static_cast<unsigned>(s))

// The class each item is declared with must be a menu item.
#define ITEM(item, cls) (static_cast<const ::MenuItem*>(static_cast<const cls*>(&(item))))

#define CATALOGUE_PATCHED(name, param, item, cls, lo, hi)                                                              \
	{"patched", name, static_cast<int32_t>(param), ITEM(item, cls), false, lo, hi},
#define CATALOGUE_UNPATCHED(name, param, item, cls, lo, hi)                                                            \
	{"unpatched", name, static_cast<int32_t>(param), ITEM(item, cls), false, lo, hi},
#define CATALOGUE_CABLE(name, source, destination, item, cls, lo, hi)                                                  \
	{"cable", name, static_cast<int32_t>(source), ITEM(item, cls), false, lo, hi},
#define CATALOGUE_MENU(name, route, item, cls, read_only) {route, name, -1, ITEM(item, cls), read_only, 0, 0},
#define CATALOGUE_ITEM(name, item, cls, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, via)
#define CATALOGUE_CABLE_DESTINATION(name, param, patch_cable_name, sources)
const Entry kSettings[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_PATCHED
#undef CATALOGUE_UNPATCHED
#undef CATALOGUE_CABLE
#undef CATALOGUE_MENU
#undef CATALOGUE_CABLE_DESTINATION

#define CATALOGUE_PATCHED(name, param, item, cls, lo, hi)
#define CATALOGUE_UNPATCHED(name, param, item, cls, lo, hi)
#define CATALOGUE_CABLE(name, source, destination, item, cls, lo, hi)
#define CATALOGUE_MENU(name, route, item, cls, read_only)
#define CATALOGUE_CABLE_DESTINATION(name, param, patch_cable_name, sources)                                           \
	{name, static_cast<int32_t>(param), patch_cable_name, sources},
const CableDestinationEntry kDestinations[] = {
#include "edit/catalogue.g.inc"
};

} // namespace

int main() {
	namespace params = deluge::modulation::params;
	int failures = 0;
	for (const Entry& e : kSettings) {
		if (e.item == nullptr) {
			std::fprintf(stdout, "FAIL %s: no menu item\n", e.name);
			failures++;
		}
		std::fprintf(stdout, "%s\t%s\t%d\t%d\t%lld\t%lld\n", e.kind, e.name, static_cast<int>(e.param), e.read_only ? 1 : 0,
		             static_cast<long long>(e.min), static_cast<long long>(e.max));
	}
	for (const CableDestinationEntry& d : kDestinations) {
		if (d.param < 0 || d.param >= params::kNumParams) {
			std::fprintf(stdout, "FAIL %s: param %d isn't a patched param\n", d.name, static_cast<int>(d.param));
			failures++;
		}
		// The firmware's own name for the param must be the table's <patchCable> name.
		const char* file_name = params::paramNameForFile(params::Kind::UNPATCHED_SOUND, d.param);
		if (std::string_view(file_name) != d.patch_cable_name) {
			std::fprintf(stdout, "FAIL %s: the firmware names param %d `%s`, the table `%s`\n", d.name,
			            static_cast<int>(d.param), file_name, d.patch_cable_name);
			failures++;
		}
		std::fprintf(stdout, "destination\t%s\t%d\t%u\n", d.name, static_cast<int>(d.param), d.sources);
	}
	std::fprintf(stdout, "%zu settings, %zu destination targets, %d failures\n", std::size(kSettings), std::size(kDestinations),
	            failures);
	return failures == 0 ? 0 : 1;
}
