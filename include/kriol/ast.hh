#ifndef _KRIOL_AST_HEADER
#define _KRIOL_AST_HEADER

#include <algorithm>
#include <string>
#include <vector>
#include <memory>
#include <utility>

#include "type.hh"


namespace kriol {
namespace ast {

    // Forward declarations for Visitor
    class Expr;
    class VarDeclSttmt;
    class MoldaDeclSttmt;
    class BlockSttmt;
    class FuncArgs;
    class FuncDeclSttmt;
    class IfSttmt;
    class WhileSttmt;
    class JumpSttmt;
    class ReturnSttmt;
    class FuncCallArgs;
    class FunCallExpr;
    class BinExpr;
    class LiteralExpr;
    class ExprSttmt;
    class IdentExpr;
    class ParExpr;
    class AssignExpr;
    class ForSttmt;
    class ImportSttmt;
    class ArrayAccessExpr;
    class MemberAccessExpr;
    class QualifiedAccessExpr;
    class ArrayLiteralExpr;
    class ArrayRepeatExpr;
    class RecordLiteralExpr;
    class FStringExpr;
    class UnaryExpr;
    class CastExpr;
    class TypeCallExpr;
    class SpiaSttmt;

    class Visitor {
    public:
        virtual ~Visitor() = default;
        virtual void visit(VarDeclSttmt& node) = 0;
        virtual void visit(MoldaDeclSttmt& node) = 0;
        virtual void visit(BlockSttmt& node) = 0;
        virtual void visit(FuncArgs& node) = 0;
        virtual void visit(FuncDeclSttmt& node) = 0;
        virtual void visit(IfSttmt& node) = 0;
        virtual void visit(WhileSttmt& node) = 0;
        virtual void visit(JumpSttmt& node) = 0;
        virtual void visit(ReturnSttmt& node) = 0;
        virtual void visit(FuncCallArgs& node) = 0;
        virtual void visit(FunCallExpr& node) = 0;
        virtual void visit(BinExpr& node) = 0;
        virtual void visit(LiteralExpr& node) = 0;
        virtual void visit(ExprSttmt& node) = 0;
        virtual void visit(IdentExpr& node) = 0;
        virtual void visit(ParExpr& node) = 0;
        virtual void visit(AssignExpr& node) = 0;
        virtual void visit(ForSttmt& node) = 0;
        virtual void visit(ImportSttmt& node) = 0;
        virtual void visit(ArrayAccessExpr& node) = 0;
        virtual void visit(MemberAccessExpr& node) = 0;
        virtual void visit(QualifiedAccessExpr& node) = 0;
        virtual void visit(ArrayLiteralExpr& node) = 0;
        virtual void visit(ArrayRepeatExpr& node) = 0;
        virtual void visit(RecordLiteralExpr& node) = 0;
        virtual void visit(FStringExpr& node) = 0;
        virtual void visit(UnaryExpr& node) = 0;
        virtual void visit(CastExpr& node) = 0;
        virtual void visit(TypeCallExpr& node) = 0;
        virtual void visit(SpiaSttmt& node) = 0;
    };

    class Sttmt {
    public:
        int LineNum = 0;
        virtual ~Sttmt() = default;
        virtual void accept(Visitor& v) = 0;
    };

    class Expr : public Sttmt {
    public:
        Type ResolvedType;
        // Height of this expression tree, maintained by the constructors.
        int Depth = 1;
        virtual ~Expr() = default;
    };

    inline int depthOf(const std::unique_ptr<Expr>& expr) { return expr ? expr->Depth : 0; }

    class VarDeclSttmt : public Sttmt {
    public:
        kriol::Type Type;
        std::string Name;
        std::unique_ptr<Expr> Value;
        bool IsParam = false;
        bool IsArray = false;
        std::size_t ArraySize = 0;

        VarDeclSttmt(kriol::Type Type, std::string Name, std::unique_ptr<Expr> Value)
            : Type(std::move(Type)), Name(std::move(Name)), Value(std::move(Value)) {}
        void accept(Visitor& v) override { v.visit(*this); }
        void SetType(kriol::Type type) { Type = std::move(type); }
    };

    class MoldaDeclSttmt : public Sttmt {
    public:
        std::string Name;
        std::vector<std::unique_ptr<VarDeclSttmt>> Fields;

        explicit MoldaDeclSttmt(std::string name) : Name(std::move(name)) {}
        void AddField(std::unique_ptr<VarDeclSttmt> field) {
            Fields.push_back(std::move(field));
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class BlockSttmt : public Sttmt {
    public:
        std::vector<std::unique_ptr<Sttmt>> SttmtList;
        bool BracketsOn = false;

        void AddSttmt(std::unique_ptr<Sttmt> sttmt) { SttmtList.push_back(std::move(sttmt)); }
        void UseBrackets() { BracketsOn = true; }
        void DontUseBrackets() { BracketsOn = false; }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class FuncArgs {
    public:
        std::vector<std::unique_ptr<VarDeclSttmt>> Args;
        void AddArg(std::unique_ptr<VarDeclSttmt> Arg) { Args.push_back(std::move(Arg)); }
        void accept(Visitor& v) { v.visit(*this); }
    };

    class FuncDeclSttmt : public Sttmt {
    public:
        kriol::Type Type;
        std::string Name;
        std::unique_ptr<FuncArgs> Args;
        std::unique_ptr<BlockSttmt> Body;
        // Name of the error type after ':' in the signature; empty when the
        // function cannot fail.
        std::string ErrorTypeName;

        bool CanFail() const { return !ErrorTypeName.empty(); }

        FuncDeclSttmt(kriol::Type Type, std::string Name, std::unique_ptr<FuncArgs> Args, std::unique_ptr<BlockSttmt> Body)
            : Type(std::move(Type)), Name(std::move(Name)), Args(std::move(Args)), Body(std::move(Body)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class IfSttmt : public Sttmt {
    public:
        std::unique_ptr<Sttmt> Init;
        std::unique_ptr<Expr> Cond;
        std::unique_ptr<BlockSttmt> Then;
        std::unique_ptr<BlockSttmt> Else;

        IfSttmt(std::unique_ptr<Expr> Cond, std::unique_ptr<BlockSttmt> Then, std::unique_ptr<BlockSttmt> Else)
            : Cond(std::move(Cond)), Then(std::move(Then)), Else(std::move(Else)) {}
        IfSttmt(std::unique_ptr<Sttmt> Init, std::unique_ptr<Expr> Cond, std::unique_ptr<BlockSttmt> Then, std::unique_ptr<BlockSttmt> Else)
            : Init(std::move(Init)), Cond(std::move(Cond)), Then(std::move(Then)), Else(std::move(Else)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class WhileSttmt : public Sttmt {
    public:
        std::unique_ptr<Expr> Cond;
        std::unique_ptr<BlockSttmt> Do;

        WhileSttmt(std::unique_ptr<Expr> Cond, std::unique_ptr<BlockSttmt> Do)
            : Cond(std::move(Cond)), Do(std::move(Do)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class JumpSttmt : public Sttmt {
    public:
        std::string Name;

        JumpSttmt(std::string Name) : Name(std::move(Name)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class ReturnSttmt : public JumpSttmt {
    public:
        std::unique_ptr<Expr> ReturnValue;
        // True for 'lansa <error>;', which fails the enclosing function
        // instead of returning a value.
        bool Throws = false;

        ReturnSttmt(std::unique_ptr<Expr> ReturnValue)
            : JumpSttmt("return"), ReturnValue(std::move(ReturnValue)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class FuncCallArgs {
    public:
        std::vector<std::unique_ptr<Expr>> Args;
        void AddArg(std::unique_ptr<Expr> Arg) { Args.push_back(std::move(Arg)); }
        void accept(Visitor& v) { v.visit(*this); }
    };

    class FunCallExpr : public Expr {
    public:
        std::unique_ptr<Expr> Callee;
        std::unique_ptr<FuncCallArgs> Args;
        // Set by sema when the callee declares an error type, so the call
        // yields a value or an error that must be handled.
        bool Fallible = false;
        // Whether a 'spia' before the call handles the error. An
        // unhandled error stops the program at the call.
        bool ErrorHandled = false;

        FunCallExpr(std::unique_ptr<Expr> Callee, std::unique_ptr<FuncCallArgs> Args)
            : Callee(std::move(Callee)), Args(std::move(Args)) {
            int deepest = depthOf(this->Callee);
            if (this->Args)
                for (const auto& arg : this->Args->Args)
                    deepest = std::max(deepest, depthOf(arg));
            Depth = 1 + deepest;
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class BinExpr : public Expr {
    public:
        std::string Op;
        std::unique_ptr<Expr> LHS;
        std::unique_ptr<Expr> RHS;

        BinExpr(std::string Op, std::unique_ptr<Expr> LHS, std::unique_ptr<Expr> RHS)
            : Op(std::move(Op)), LHS(std::move(LHS)), RHS(std::move(RHS)) {
            Depth = 1 + std::max(depthOf(this->LHS), depthOf(this->RHS));
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class LiteralExpr : public Expr {
    public:
        kriol::Type Type;
        std::string Value;

        LiteralExpr(kriol::Type Type, std::string Value)
            : Type(std::move(Type)), Value(std::move(Value)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class ExprSttmt : public Expr {
    public:
        std::unique_ptr<Expr> Expression;

        ExprSttmt(std::unique_ptr<Expr> Expression)
            : Expression(std::move(Expression)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class IdentExpr : public Expr {
    public:
        std::string Name;
        // Set by sema to the full name of the global variable or the function
        // it names; empty for a local variable or a built-in.
        std::string FullName;

        IdentExpr(std::string Name) : Name(std::move(Name)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class ParExpr : public Expr {
    public:
        std::unique_ptr<Expr> Content;

        ParExpr(std::unique_ptr<Expr> Content) : Content(std::move(Content)) {
            Depth = 1 + depthOf(this->Content);
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class ArrayAccessExpr : public Expr {
    public:
        std::unique_ptr<Expr> Base;
        std::unique_ptr<Expr> Index;

        ArrayAccessExpr(std::unique_ptr<Expr> Base, std::unique_ptr<Expr> Index)
            : Base(std::move(Base)), Index(std::move(Index)) {
            Depth = 1 + std::max(depthOf(this->Base), depthOf(this->Index));
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class MemberAccessExpr : public Expr {
    public:
        std::unique_ptr<Expr> Base;
        std::string Member;

        MemberAccessExpr(std::unique_ptr<Expr> base, std::string member)
            : Base(std::move(base)), Member(std::move(member)) {
            Depth = 1 + depthOf(Base);
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class QualifiedAccessExpr : public Expr {
    public:
        std::unique_ptr<Expr> Qualifier;
        std::string Member;

        QualifiedAccessExpr(std::unique_ptr<Expr> qualifier, std::string member)
            : Qualifier(std::move(qualifier)), Member(std::move(member)) {
            Depth = 1 + depthOf(Qualifier);
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class ArrayLiteralExpr : public Expr {
    public:
        std::vector<std::unique_ptr<Expr>> Elements;
        kriol::Type ExplicitElementType;

        void addElement(std::unique_ptr<Expr> element) {
            Depth = std::max(Depth, 1 + depthOf(element));
            Elements.push_back(std::move(element));
        }

        void SetExplicitElementType(kriol::Type type) {
            ExplicitElementType = std::move(type);
        }

        void accept(Visitor& v) override { v.visit(*this); }
    };

    /// Array repeat initializer: `[fill; N]`.
    /// Declares a fully-initialized array where every element is a copy of fill.
    class ArrayRepeatExpr : public Expr {
    public:
        std::unique_ptr<Expr> Fill;
        std::size_t           Count;

        ArrayRepeatExpr(std::unique_ptr<Expr> fill, std::size_t count)
            : Fill(std::move(fill)), Count(count) {
            Depth = 1 + depthOf(Fill);
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class RecordLiteralExpr : public Expr {
    public:
        struct FieldInit {
            std::string Name;
            std::unique_ptr<Expr> Value;
        };

        std::string TypeName;
        std::vector<FieldInit> Fields;

        explicit RecordLiteralExpr(std::string typeName)
            : TypeName(std::move(typeName)) {}

        void AddField(std::string name, std::unique_ptr<Expr> value) {
            Depth = std::max(Depth, 1 + depthOf(value));
            Fields.push_back({std::move(name), std::move(value)});
        }

        void accept(Visitor& v) override { v.visit(*this); }
    };

    class AssignExpr : public Expr {
    public:
        std::string AssignOp;
        std::unique_ptr<Expr> Assignee;
        std::unique_ptr<Expr> Assigned;

        AssignExpr(std::string AssignOp, std::unique_ptr<Expr> Assignee, std::unique_ptr<Expr> Assigned)
            : AssignOp(std::move(AssignOp)), Assignee(std::move(Assignee)), Assigned(std::move(Assigned)) {
            Depth = 1 + std::max(depthOf(this->Assignee), depthOf(this->Assigned));
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class ForSttmt : public Sttmt {
    public:
        std::unique_ptr<Sttmt> Start;
        std::unique_ptr<Expr> Cond;
        std::unique_ptr<Expr> After;
        std::unique_ptr<BlockSttmt> Then;

        ForSttmt(std::unique_ptr<Sttmt> Start, std::unique_ptr<Expr> Cond, std::unique_ptr<Expr> After, std::unique_ptr<BlockSttmt> Then)
            : Start(std::move(Start)), Cond(std::move(Cond)), After(std::move(After)), Then(std::move(Then)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class SpiaSttmt : public Sttmt {
    public:
        std::unique_ptr<BlockSttmt> Body;
        std::string ErrName;                 // empty when there is no oops
        std::unique_ptr<BlockSttmt> Oops;    // null when absent
        std::unique_ptr<BlockSttmt> Sempri;  // null when absent

        SpiaSttmt(std::unique_ptr<BlockSttmt> Body, std::string ErrName, std::unique_ptr<BlockSttmt> Oops,
                  std::unique_ptr<BlockSttmt> Sempri)
            : Body(std::move(Body)), ErrName(std::move(ErrName)), Oops(std::move(Oops)), Sempri(std::move(Sempri)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class ImportSttmt : public Sttmt {
    public:
        std::string Import;

        ImportSttmt(std::string Import) : Import(std::move(Import)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class FStringExpr : public Expr {
    public:
        struct Segment {
            std::string text;
            std::unique_ptr<Expr> expr;
        };
        std::vector<Segment> Parts;

        void addText(const std::string& t) { Parts.push_back({t, nullptr}); }
        void addExpr(std::unique_ptr<Expr> e) {
            Depth = std::max(Depth, 1 + depthOf(e));
            Parts.push_back({"", std::move(e)});
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    class UnaryExpr : public Expr {
    public:
        std::string Op;
        std::unique_ptr<Expr> Operand;

        UnaryExpr(std::string op, std::unique_ptr<Expr> operand)
            : Op(std::move(op)), Operand(std::move(operand)) {
            Depth = 1 + depthOf(Operand);
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    /// Explicit conversion `(Type) operand`.
    class CastExpr : public Expr {
    public:
        kriol::Type Target;
        std::unique_ptr<Expr> Operand;

        CastExpr(kriol::Type target, std::unique_ptr<Expr> operand)
            : Target(std::move(target)), Operand(std::move(operand)) {
            Depth = 1 + depthOf(Operand);
        }
        void accept(Visitor& v) override { v.visit(*this); }
    };

    /// `Type::Function(args)`: a call to a function that belongs to a type.
    /// Sema resolves `Function`; the grammar accepts any name.
    class TypeCallExpr : public FunCallExpr {
    public:
        kriol::Type OwnerType;
        std::string Function;

        TypeCallExpr(kriol::Type owner, std::string function, std::unique_ptr<FuncCallArgs> args)
            : FunCallExpr(nullptr, std::move(args)), OwnerType(std::move(owner)), Function(std::move(function)) {}
        void accept(Visitor& v) override { v.visit(*this); }
    };

    /// Strips any number of ParExpr wrappers and returns the underlying
    /// IdentExpr, or nullptr if the expression is not a bare identifier.
    inline IdentExpr* unwrapIdentExpr(Expr* expr) {
        while (auto* par = dynamic_cast<ParExpr*>(expr))
            expr = par->Content.get();
        return dynamic_cast<IdentExpr*>(expr);
    }

}
}

#endif // _KRIOL_AST_HEADER
