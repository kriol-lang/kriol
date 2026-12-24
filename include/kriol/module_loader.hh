#ifndef KRIOL_MODULE_LOADER_HH
#define KRIOL_MODULE_LOADER_HH

#include "cli.hh"
#include "source_module.hh"

#include <string>
#include <vector>

namespace kriol {

struct LoadedProgram {
    SourceModules modules;
    std::vector<std::string> errors;
};

// Parses a program and the files it imports, directly or not. `impristan name;`
// stands for name.kriol, or name.kr, in the folder of the file it is written in.
LoadedProgram loadProgram(const std::string& input, cli::CompileInputKind inputKind,
                          const std::string& sourceName);

} // namespace kriol

#endif // KRIOL_MODULE_LOADER_HH
