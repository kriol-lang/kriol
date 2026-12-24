#ifndef KRIOL_PATHS_HH
#define KRIOL_PATHS_HH

#include <filesystem>
#include <string>

namespace kriol {

// Paths are UTF-8 strings in the compiler (main.cc converts the Windows command
// line), but std::filesystem reads narrow strings in the ANSI code page there.
inline std::filesystem::path pathFromUtf8(const std::string& path) {
    return std::filesystem::u8path(path);
}

inline std::string pathToUtf8(const std::filesystem::path& path) {
    return path.u8string();
}

} // namespace kriol

#endif // KRIOL_PATHS_HH
