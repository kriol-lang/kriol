#include "../../include/kriol/module_loader.hh"
#include "../../include/kriol/constants.hh"
#include "../../include/kriol/diagnostic.hh"
#include "../../include/kriol/paths.hh"

#include <algorithm>
#include <filesystem>
#include <optional>
#include <system_error>
#include <unordered_set>
#include <utility>

namespace fs = std::filesystem;

namespace kriol {

namespace {

class ModuleLoader {
public:
    LoadedProgram load(const std::string& input, cli::CompileInputKind inputKind, const std::string& sourceName) {
        cli::ParsedSource source = cli::KriolLangParserWrapper::ParseCode(input, inputKind, sourceName);
        if (inputKind == cli::CompileInputKind::File)
            addFile("", pathFromUtf8(input), sourceName, std::move(source));
        else
            addText(sourceName, std::move(source));
        return std::move(Loaded);
    }

private:
    // A file whose imports are being loaded.
    struct OpenFile {
        fs::path path;
        std::string sourceFile;
    };

    LoadedProgram Loaded;
    std::vector<OpenFile> OpenFiles;
    std::unordered_set<std::string> KnownModules;

    void addError(const std::string& sourceFile, int line, const std::string& message) {
        Loaded.errors.push_back(DiagnosticPrefix(sourceFile, line, "erro") + message);
    }

    static std::vector<const ast::ImportSttmt*> importsOf(const ast::BlockSttmt* program) {
        std::vector<const ast::ImportSttmt*> imports;
        if (!program) return imports;
        for (const auto& statement : program->SttmtList)
            if (const auto* import = dynamic_cast<const ast::ImportSttmt*>(statement.get()))
                imports.push_back(import);
        return imports;
    }

    // Text has no folder where its modules could be.
    void addText(const std::string& sourceName, cli::ParsedSource source) {
        Loaded.errors = std::move(source.errors);
        for (const auto* import : importsOf(source.program.get()))
            addError(sourceName, import->LineNum, "só um ficheiro pode importar módulos; para usar 'impristan', "
                     "põe este código num ficheiro");
        Loaded.modules.push_back({"", sourceName, std::move(source.program)});
    }

    // Adds a file after the ones it imports. With a syntax error its imports may
    // not be what was meant, so they are left alone.
    void addFile(const std::string& module, const fs::path& path, const std::string& sourceFile,
                 cli::ParsedSource source) {
        if (!source.errors.empty()) {
            Loaded.errors.insert(Loaded.errors.end(), source.errors.begin(), source.errors.end());
            return;
        }
        OpenFiles.push_back({path, sourceFile});
        for (const auto* import : importsOf(source.program.get()))
            addImport(*import);
        OpenFiles.pop_back();
        Loaded.modules.push_back({module, sourceFile, std::move(source.program)});
    }

    void addImport(const ast::ImportSttmt& import) {
        const auto path = findModule(import);
        if (!path || closesCircle(import, *path) || !KnownModules.insert(import.Module).second)
            return;
        const std::string sourceFile = pathToUtf8(*path);
        addFile(import.Module, *path, sourceFile,
                cli::KriolLangParserWrapper::ParseCode(sourceFile, cli::CompileInputKind::File, sourceFile));
    }

    // The file of a module, or nothing after reporting why there is none.
    std::optional<fs::path> findModule(const ast::ImportSttmt& import) {
        const OpenFile& importer = OpenFiles.back();
        const fs::path folder = importer.path.parent_path();
        const fs::path standard = folder / pathFromUtf8(import.Module + "." KR_STANDARD_FILE_EXTENSION);
        const fs::path alternative = folder / pathFromUtf8(import.Module + "." KR_ALTERNATIVE_FILE_EXTENSION);
        std::error_code ignored;
        const bool hasStandard = fs::is_regular_file(standard, ignored);
        const bool hasAlternative = fs::is_regular_file(alternative, ignored);

        if (hasStandard != hasAlternative)
            return hasStandard ? standard : alternative;

        const std::string files = "'" + pathToUtf8(standard) + (hasStandard ? "' e '" : "' ou '")
            + pathToUtf8(alternative) + "'";
        addError(importer.sourceFile, import.LineNum, hasStandard
            ? "o módulo '" + import.Module + "' é ambíguo: existem os ficheiros " + files
                + "; apaga um deles ou muda-lhe o nome"
            : "o módulo '" + import.Module + "' não existe; era esperado no ficheiro " + files);
        return std::nullopt;
    }

    // Reports an import of a file that is itself waiting for this import.
    bool closesCircle(const ast::ImportSttmt& import, const fs::path& path) {
        const auto start = std::find_if(OpenFiles.begin(), OpenFiles.end(), [&](const OpenFile& file) {
            std::error_code ignored;
            return fs::equivalent(file.path, path, ignored);
        });
        if (start == OpenFiles.end()) return false;

        std::string message = "importação circular: '" + pathToUtf8(start->path.stem()) + "' importa ";
        for (auto file = start + 1; file != OpenFiles.end(); ++file)
            message += "'" + pathToUtf8(file->path.stem()) + "', que importa ";
        addError(OpenFiles.back().sourceFile, import.LineNum,
                 message + "'" + pathToUtf8(start->path.stem()) + "'; um módulo não pode depender de si próprio");
        return true;
    }
};

} // namespace

LoadedProgram loadProgram(const std::string& input, cli::CompileInputKind inputKind,
                          const std::string& sourceName) {
    return ModuleLoader().load(input, inputKind, sourceName);
}

} // namespace kriol
