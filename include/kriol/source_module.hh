#ifndef KRIOL_SOURCE_MODULE_HH
#define KRIOL_SOURCE_MODULE_HH

#include "ast.hh"
#include "qualified_name.hh"

#include <memory>
#include <string>
#include <vector>

namespace kriol {

// One source file of a program.
struct SourceModule {
    // The name other files import it by; empty for the main file.
    std::string Name;
    // How error messages name the file.
    std::string SourceFile;
    std::unique_ptr<ast::BlockSttmt> Program;

    bool isMain() const { return Name.empty(); }

    // The name that tells an item of this file from those of the other files.
    // Those of the main file keep the name they are declared with.
    std::string fullName(const std::string& item) const {
        return qualifiedName(Name, item);
    }
};

// The files of a program, each one after those it imports: the main file is the last.
using SourceModules = std::vector<SourceModule>;

} // namespace kriol

#endif // KRIOL_SOURCE_MODULE_HH
