#ifndef _KRIOL_SEMA_HEADER
#define _KRIOL_SEMA_HEADER

#include "diagnostic.hh"
#include "ast.hh"
#include "constants.hh"
#include "prelude.hh"
#include "global_init_order.hh"
#include "source_module.hh"

#include <memory>
#include <string>
#include <string_view>
#include <vector>
#include <unordered_map>
#include <unordered_set>
#include <optional>

namespace kriol {
namespace sema {

    class SemanticAnalyzer : public ast::Visitor {
    private:
        // Scoped symbol table: each entry is one scope level (name -> Kriol type)
        std::vector<std::unordered_map<std::string, Type>> SymbolScopes;

        struct RecordInfo {
            std::vector<ast::VarDeclSttmt*> fields;
            std::unordered_map<std::string, std::size_t> fieldIndex;
            std::size_t storageBytes = 0;
        };

        // Signature record for a user-defined function
        struct FuncInfo {
            Type retType;
            std::vector<Type> paramTypes;
            bool canFail = false;
        };

        // Known user-defined functions (full name -> signature)
        std::unordered_map<std::string, FuncInfo> FunctionTable;

        // The global variables declared so far, in every file (full name -> type)
        std::unordered_map<std::string, Type> GlobalTable;

        // Known record types (full name -> fields), including the built-in Erru
        std::unordered_map<std::string, RecordInfo> RecordTable;
        std::unique_ptr<ast::MoldaDeclSttmt> ErrorTypeDecl = prelude::makeErrorTypeDecl();

        // Return type of the function currently being analysed ("" at top level)
        Type CurrFuncRetType;
        std::string CurrFuncName;

        // How many loops deep we currently are (used for break/continue validation)
        int LoopDepth = 0;

        // Inside a sempri these count only the spia and oops nested in it: what
        // encloses the sempri cannot catch an error raised inside it.
        int SpiaBodyDepth = 0;
        int OopsDepth = 0;
        // Bodies of a spia that has an oops, which catches what they raise.
        int CatchingSpiaDepth = 0;
        // The LoopDepth on entering the innermost sempri, -1 outside one.
        int SempriLoopDepth = -1;

        bool insideSempri() const { return SempriLoopDepth >= 0; }

        // How many function bodies deep we currently are (nested functions are
        // not supported and must be rejected).
        int FunctionDepth = 0;

        // Whether the function being analysed declares an error type.
        bool CurrFuncCanFail = false;

        // The fallible call that the 'spia' before it handles;
        // any other fallible call is an unhandled error.
        const ast::FunCallExpr* HandledCall = nullptr;

        // The variable whose initializer is being analysed, which must not
        // read the variable itself.
        std::string InitializingVar;

        // Aggregate literals codegen builds in their destination instead of a stack temporary.
        std::unordered_set<const ast::Expr*> InPlaceLiterals;

        // For the globals of the current file: those of the files it imports
        // already have their values when its own are initialized.
        GlobalInitOrder InitOrder;

        // Collected errors
        std::vector<std::string> Errors;

        // Collected warnings: problems that do not stop compilation
        std::vector<std::string> Warnings;

        // The file being analysed
        const SourceModule* CurrentModule = nullptr;
        // The modules the file being analysed imports
        std::unordered_set<std::string> ImportedModules;

        // The "file:line: erro: " and "file:line: aviso: " message prefixes.
        std::string errLoc(int lineNum) const { return DiagnosticPrefix(CurrentModule->SourceFile, lineNum, "erro"); }
        std::string warnLoc(int lineNum) const { return DiagnosticPrefix(CurrentModule->SourceFile, lineNum, "aviso"); }

        // --- scope helpers ---
        void pushScope() {
            SymbolScopes.push_back({});
        }
        void popScope()  {
            if (!SymbolScopes.empty()) SymbolScopes.pop_back();
        }

        void declareVar(const std::string& name, const Type& type) {
            if (!SymbolScopes.empty())
                SymbolScopes.back()[name] = type;
        }

        // Returns the Kriol type of the variable if found in any scope, or empty string.
        std::optional<Type> lookupVar(const std::string& name) const {
            for (auto it = SymbolScopes.rbegin(); it != SymbolScopes.rend(); ++it) {
                auto found = it->find(name);
                if (found != it->end()) return found->second;
            }
            return std::nullopt;
        }

        // Returns true if every reachable code path in the block ends with a
        // return or a call to paniku()/sai(). Conservative: of the branching
        // statements, only if/else with both branches returning counts.
        bool blockDefinitelyReturns(ast::BlockSttmt* block) const;

        // Returns true if assigning/returning `from` where `to` is expected
        // is a legal implicit widening (int->num, bool->int, bool->num).
        static bool isWideningCoercion(const Type& from, const Type& to);
        static bool integerLiteralFits(const ast::Expr* expr, const Type& to);
        static bool canCoerceExprTo(const ast::Expr* expr, const Type& to);
        static bool isPrintableType(const Type& type, bool allowArray);

        // Whether `op` is a bitwise binary operator ("&", "|" or "^").
        static bool isBitwiseOp(std::string_view op);

        void visitArgs(ast::FunCallExpr& node);

        // Reports an error unless argument `index` of `callee` has type `expected`.
        void expectArgType(ast::FunCallExpr& node, std::size_t index, const Type& expected,
                           const std::string& callee);

        // Reports an error if 'spia' or 'lansa' is used outside a function
        // that declares an error type and outside a spia body or oops, or
        // where its error would leave a sempri.
        void requireFallibleFunction(const std::string& keyword, int lineNum);
        void reportJumpOutOfSempri(const std::string& keyword, int lineNum);

        // Reports an error if `name` is the variable whose initializer is
        // being analysed.
        void checkNotSelfInitialized(const std::string& name, int lineNum);

        bool atModuleScope() const { return FunctionDepth == 0 && SymbolScopes.size() == 1; }
        bool isGlobalName(const std::string& name) const;
        void noteVarUse(const std::string& name, int lineNum);
        // The type of the variable `ident` names, or nothing after reporting
        // that there is none: `undeclared` is the error for a name of this file.
        std::optional<Type> resolveVariable(ast::IdentExpr& ident, int lineNum, const std::string& undeclared);
        // The signature of the function `callee` names, or null after reporting
        // that there is none.
        const FuncInfo* resolveFunction(ast::IdentExpr& callee, int lineNum);
        void noteUserCall(const std::string& callee, int lineNum);

        // The call under any parentheses, or null if `expr` is not a call.
        static ast::FunCallExpr* unwrapCallExpr(ast::Expr* expr);

        // Visits the operand of 'spia' and checks it is a call to
        // a function that can fail. Returns false after reporting an error.
        bool visitFallibleOperand(ast::Expr* operand, const std::string& keyword, int lineNum);

        // Pre-registers a function's full signature into FunctionTable without
        // visiting the body. Called in the first pass of Check().
        void registerFuncSignature(ast::FuncDeclSttmt& node);

        // `builtin` skips the reserved-name check, which rejects user
        // declarations of built-in types.
        void registerRecord(ast::MoldaDeclSttmt& node, bool builtin = false);
        void checkModule(const SourceModule& module);
        void registerImports(const SourceModule& module);
        void reportMisplacedImport(int lineNum);
        // Reports an error unless this file imports `module`, to use its `item`.
        bool requireImported(const std::string& module, const std::string& item, int lineNum);
        void reportMissingItem(const std::string& module, const std::string& kind, const std::string& item,
                               int lineNum);
        // The full name of the record that `name` stands for in the source, or
        // nothing after reporting that there is none: `undeclared` is the error
        // for a name of this file.
        std::optional<std::string> resolveRecordName(const std::string& name, int lineNum,
                                                     const std::string& undeclared);
        // Gives the records in `type` their full names, so it takes each type of
        // the source only once. Returns false after reporting one that does not exist.
        bool resolveType(Type& type, int lineNum, const std::string& context);

        // Approximate storage size of a value of `type` (ignores padding),
        // saturating instead of overflowing for huge arrays.
        std::size_t storageBytes(const Type& type) const;

        void markInPlace(const ast::Expr* value) { if (value) InPlaceLiterals.insert(value); }
        void rejectLargeTemporary(const ast::Expr& literal, const Type& type, int lineNum);

        // Validates that a condition expression has a type usable in a branch
        // (bool or numeric). Anything else cannot be lowered to a truth value.
        void checkConditionType(const ast::Expr* cond, int lineNum);

        // Validates that a literal's textual value actually fits the host
        // representation used during codegen (i64 / double), so codegen never
        // throws on std::stoll/std::stod.
        void validateLiteralRange(ast::LiteralExpr& node);
        bool validateArrayInitializer(const Type& expectedType,
                                      ast::Expr* init,
                                      int lineNum,
                                      const std::string& context);
        Type resolveAssignableType(ast::Expr* expr, int lineNum);


        // Checks if a name is reserved and cannot be declared (used for variables, parameters, functions).
        static bool isReservedKeyword(const std::string& name);

        // Checks if a name is reserved and cannot be declared, and if so adds an error.
        bool checkDeclaredNameValid(const std::string& name, const std::string& kind, int lineNum);

        // Visits a value stored into an array of type `expected`: an array
        // initializer is validated against it, any other expression must have
        // exactly that type. `context` names the destination in errors.
        bool visitArrayValue(ast::Expr* value, const Type& expected, int lineNum,
                             const std::string& context);

        // Adds an error message to the error list
        void addError(const std::string& msg) { Errors.push_back(asWrittenInFile(msg)); }
        void addWarning(const std::string& msg) { Warnings.push_back(asWrittenInFile(msg)); }

        // Types carry the full names of their records, but a file names its own
        // without the module: takes it out of the names quoted in a message.
        std::string asWrittenInFile(std::string message) const;

    public:
        SemanticAnalyzer() = default;

        // Entry point: walk every file of the program and collect errors.
        void Check(const SourceModules& modules);

        bool HasErrors() const { return !Errors.empty(); }
        const std::vector<std::string>& GetErrors() const { return Errors; }
        const std::vector<std::string>& GetWarnings() const { return Warnings; }

        // --- visitor overrides ---
        void visit(ast::VarDeclSttmt&      node) override;
        void visit(ast::MoldaDeclSttmt&    node) override;
        void visit(ast::BlockSttmt&        node) override;
        void visit(ast::FuncArgs&          node) override;
        void visit(ast::FuncDeclSttmt&     node) override;
        void visit(ast::IfSttmt&           node) override;
        void visit(ast::WhileSttmt&        node) override;
        void visit(ast::JumpSttmt&         node) override;
        void visit(ast::ReturnSttmt&       node) override;
        void visit(ast::FuncCallArgs&      node) override;
        void visit(ast::FunCallExpr&       node) override;
        void visit(ast::BinExpr&           node) override;
        void visit(ast::LiteralExpr&       node) override;
        void visit(ast::ExprSttmt&         node) override;
        void visit(ast::IdentExpr&         node) override;
        void visit(ast::ParExpr&           node) override;
        void visit(ast::ArrayAccessExpr&   node) override;
        void visit(ast::MemberAccessExpr&  node) override;
        void visit(ast::ArrayLiteralExpr&  node) override;
        void visit(ast::ArrayRepeatExpr&   node) override;
        void visit(ast::RecordLiteralExpr& node) override;
        void visit(ast::AssignExpr&        node) override;
        void visit(ast::ForSttmt&          node) override;
        void visit(ast::ImportSttmt&       node) override;
        void visit(ast::FStringExpr&       node) override;
        void visit(ast::UnaryExpr&         node) override;
        void visit(ast::CastExpr&          node) override;
        void visit(ast::TypeCallExpr&      node) override;
        void visit(ast::SpiaSttmt&         node) override;
    };

} // namespace sema
} // namespace kriol

#endif // _KRIOL_SEMA_HEADER
