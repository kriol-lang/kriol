#ifndef KRIOL_QUALIFIED_NAME_HH
#define KRIOL_QUALIFIED_NAME_HH

#include <string>
#include <utility>

namespace kriol {

// `module::item` names an item of an imported module. A name on its own, with an
// empty module, is one of the file it is written in.
inline constexpr const char* ModuleSeparator = "::";

inline std::string qualifiedName(const std::string& module, const std::string& item) {
    return module.empty() ? item : module + ModuleSeparator + item;
}

// The module and the item of a name.
inline std::pair<std::string, std::string> splitQualifiedName(const std::string& name) {
    const std::string separator = ModuleSeparator;
    const auto at = name.rfind(separator);
    if (at == std::string::npos) return {"", name};
    return {name.substr(0, at), name.substr(at + separator.size())};
}

} // namespace kriol

#endif // KRIOL_QUALIFIED_NAME_HH
