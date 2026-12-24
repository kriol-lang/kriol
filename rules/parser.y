%{
    #include "include/kriol/ast.hh"
    #include "include/kriol/cli.hh"
    #include "include/kriol/constants.hh"
    #include "include/kriol/qualified_name.hh"

    #include <algorithm>
    #include <iterator>
    #include <cstdio>
    #include <cstdlib>
    #include <iostream>
    #include <memory>

    using namespace kriol;
%}

%parse-param { kriol::ast::BlockSttmt** Program }
%locations

%code {
    extern int yylex();
    void yyerror(kriol::ast::BlockSttmt** Program, const char* err);

    // Reads tokens through kriol_lex, which remembers the line of the token
    // before the lookahead: the line a missing ';' belongs to.
    static int kriol_lex();
    #define yylex kriol_lex

    // YYERROR does not reclaim the failing action's own values: free them first.

    // Parses an array size / repeat count literal; false after reporting.
    static bool kriol_parse_array_size(const std::string& text, int line, std::size_t& size) {
        unsigned long long value = 0;
        try {
            value = std::stoull(text);
        } catch (...) {
            kriol::cli::ReportParseError(line, "o tamanho do array '" + text + "' é demasiado grande");
            return false;
        }
        if (value > KR_MAX_ARRAY_SIZE) {
            kriol::cli::ReportParseError(line, "o array tem " + text
                + " elementos, mais do que o máximo de " + std::to_string(KR_MAX_ARRAY_SIZE));
            return false;
        }
        size = static_cast<std::size_t>(value);
        return true;
    }

    static kriol::Type kriol_array_type(const std::string& element, const std::vector<std::size_t>& dims) {
        kriol::Type type = kriol::Type::FromName(element);
        for (auto it = dims.rbegin(); it != dims.rend(); ++it)
            type = kriol::Type::FixedArray(type, *it);
        return type;
    }

    static kriol::ast::VarDeclSttmt* kriol_make_array_decl(const std::string& element,
                                                           const std::vector<std::size_t>& dims,
                                                           const std::string& name) {
        auto* decl = new kriol::ast::VarDeclSttmt(kriol_array_type(element, dims), name, nullptr);
        decl->IsArray = true;
        decl->ArraySize = dims.front();
        return decl;
    }

    #define KRIOL_CHECK_DEPTH(node, line)                                           \
        do {                                                                       \
            if ((node)->Depth > KR_MAX_EXPR_DEPTH) {                               \
                kriol::cli::ReportParseError(line, "a expressão tem demasiados níveis encadeados (o limite é " \
                    + std::to_string(KR_MAX_EXPR_DEPTH) + "); divide-a em partes mais pequenas"); \
                delete (node);                                                     \
                YYERROR;                                                           \
            }                                                                      \
        } while (0)
}

%union {
    int token;
    std::string* integer;
    std::string* floatingpoint;
    std::string* string;
    kriol::ast::Expr* expr;
    kriol::ast::Sttmt* sttmt;
    kriol::ast::BlockSttmt* block;
    kriol::ast::VarDeclSttmt* vardecl;
    kriol::ast::MoldaDeclSttmt* molda;
    kriol::ast::FuncArgs* params;
    kriol::ast::FuncCallArgs* args;
    std::vector<std::size_t>* dims;
}

%destructor { delete $$; } <string> <integer> <floatingpoint>
%destructor { delete $$; } <expr> <sttmt> <block> <vardecl> <molda> <params> <args> <dims>

%token<string> IDENT "valid identifier" TYPE_IDENT "type identifier" STR_LIT "string literal" FSTR_TEXT "f-string text"
%token<integer> INT_LIT "integer literal"
%token<floatingpoint> FLOAT_LIT "floating-point literal "
%token<string> BOOL_LIT "boolean literal"
%token<token>  PLUS "+" MINUS "-" MUL "*" DIV "/" MOD "%"
%token<token>  EQ "=="  NE "!="  LT "<" LE "<=" GT ">" GE ">=" PLUS_ASSIGN "+=" MINUS_ASSIGN "-=" MUL_ASSIGN "*=" DIV_ASSIGN "/=" MOD_ASSIGN "%="
%token<token>  BIT_AND "&" BIT_OR "|" BIT_XOR "^" BIT_NOT "~" AND_ASSIGN "&=" OR_ASSIGN "|=" XOR_ASSIGN "^="
%token<token>  AND "&&" OR "||" ASSIGN "=" LCURLY "{" RCURLY "}" COMMA "," COLON ":" SEMIC ";" LBRAC "[" RBRAC "]"
%token<string> TYPE_NUM TYPE_BOOL TYPE_INT TYPE_TEXTU TYPE_PRIMITIVE
%token<token>  DIVOLVI "divolvi" PA "pa" LANSA "lansa"
%token<token>  SPIA "spia" OOPS "oops" SEMPRI "sempri"
%token<token>  NKUANTU "nkuantu" SI "si" SINON "sinon" IMPRISTAN "impristan"
%token<token> KEBRA "kebra" CONTINUA "kontinua" DOT "." COLONCOLON "::" RPAR ")" LPAR "("
%token<token> FN "fn" MOLDA "molda" NOT "!"
%token<token> FSTR_START "f-string" FSTR_END "end of f-string" FSTR_LBRACE "start of interpolation" FSTR_RBRACE "end of interpolation"

%type<expr> expression assignment_expression primary_expression postfix_expression primary_atom unary_expression initializer
            constant_expression constant logical_or_expressions logical_and_expressions
            equality_expression relational_expression bit_or_expression bit_xor_expression bit_and_expression additive_expression multiplicative_expression
            fstring fstring_parts array_initializer array_initializer_elements value_expression
            element_initializer repeat_initializer array_value
            typed_array_initializer record_literal record_field_initializers
%type<sttmt> expression_statement selection_statement iteration_statement jump_statement
             function_declaration declaration control_initializer control_initializer_statement
             if_initializer molda_declaration statement import_statement spia_statement
%type<block> compound_statement statements else_then
%type<string> declarator identifier type_specifier molda_name assignment_operator oops_binding
%type<vardecl> parameter_declaration molda_field_declaration
%type<dims> array_dims
%type<molda> molda_field_declarations
%type<params> parameter_list parameter_optional_list
%type<args> argument_list
%type<string> if_initializer_type_specifier

%left LT GT LE GE EQ NE ASSIGN
%left PLUS MINUS
%left MUL DIV
%right NOT UMINUS

%start program

%define parse.error custom
%define lr.type ielr

%%

program : statements { *Program = $1; }
        | error { *Program = nullptr; }
        ;

type_specifier : TYPE_NUM { $$ = $1; }
               | TYPE_BOOL { $$ = $1; }
               | TYPE_INT { $$ = $1; }
               | TYPE_TEXTU { $$ = $1; }
               | TYPE_PRIMITIVE { $$ = $1; }
               | molda_name { $$ = $1; }
               ;

// A molde of this file, or one of an imported module.
molda_name : TYPE_IDENT { $$ = $1; }
           | IDENT COLONCOLON TYPE_IDENT { $$ = new std::string(qualifiedName(*$1, *$3)); delete $1; delete $3; }
           ;

constant : INT_LIT   { auto lit = new ast::LiteralExpr(Type::Integer(), *$1); lit->LineNum = @$.first_line; $$ = lit; delete $1; }
         | FLOAT_LIT { auto lit = new ast::LiteralExpr(Type::Number(),  *$1); lit->LineNum = @$.first_line; $$ = lit; delete $1; }
         | BOOL_LIT  { auto lit = new ast::LiteralExpr(Type::Bool(),    *$1); lit->LineNum = @$.first_line; $$ = lit; delete $1; }
         | STR_LIT   { auto lit = new ast::LiteralExpr(Type::Text(),    *$1); lit->LineNum = @$.first_line; $$ = lit; delete $1; }
         | fstring   { $$ = $1; }
         ;

fstring : FSTR_START fstring_parts FSTR_END { $$ = $2; }
        ;

fstring_parts
    : %empty { auto fs = new ast::FStringExpr(); fs->LineNum = @$.first_line; $$ = fs; }
    | fstring_parts FSTR_TEXT { static_cast<ast::FStringExpr*>($1)->addText(*$2); delete $2; $$ = $1; }
    | fstring_parts FSTR_LBRACE constant_expression FSTR_RBRACE { static_cast<ast::FStringExpr*>($1)->addExpr(std::unique_ptr<ast::Expr>($3)); KRIOL_CHECK_DEPTH($1, @$.first_line); $$ = $1; }
    ;

identifier : IDENT { $$ = $1; }
           ;

declarator : identifier { $$ = $1; }
           ;

declaration : control_initializer SEMIC { $$ = $1; }
            ;

control_initializer : type_specifier declarator ASSIGN initializer { auto d = new ast::VarDeclSttmt(Type::FromName(*$1), *$2, std::unique_ptr<ast::Expr>($4)); d->LineNum = @$.first_line; $$ = d; delete $1; delete $2; }
                    | if_initializer_type_specifier array_dims declarator ASSIGN initializer { auto d = kriol_make_array_decl(*$1, *$2, *$3); d->Value = std::unique_ptr<ast::Expr>($5); d->LineNum = @$.first_line; $$ = d; delete $1; delete $2; delete $3; }
                    | molda_name array_dims declarator ASSIGN initializer { auto d = kriol_make_array_decl(*$1, *$2, *$3); d->Value = std::unique_ptr<ast::Expr>($5); d->LineNum = @$.first_line; $$ = d; delete $1; delete $2; delete $3; }
                    ;

control_initializer_statement : expression { auto n = new ast::ExprSttmt(std::unique_ptr<ast::Expr>($1)); n->LineNum = @$.first_line; $$ = n; }
                              | control_initializer { $$ = $1; }
                              ;

array_dims : LBRAC INT_LIT RBRAC {
                 std::size_t size = 0;
                 const bool ok = kriol_parse_array_size(*$2, @2.first_line, size);
                 delete $2;
                 if (!ok) YYERROR;
                 $$ = new std::vector<std::size_t>{size};
             }
           | array_dims LBRAC INT_LIT RBRAC {
                 std::size_t size = 0;
                 const bool ok = kriol_parse_array_size(*$3, @3.first_line, size);
                 delete $3;
                 if (!ok) { delete $1; YYERROR; }
                 $1->push_back(size);
                 $$ = $1;
             }
           ;

initializer : expression { $$ = $1; }
            | array_initializer { $$ = $1; }
            | repeat_initializer { $$ = $1; }
            // Only to point `[value] * N` to `[value; N]`.
            | array_initializer MUL INT_LIT {
                  kriol::cli::ReportParseError(@2.first_line,
                      "um array com um valor repetido escreve-se [valor; quantidade], por exemplo [0; " + *$3 + "]");
                  delete $1;
                  delete $3;
                  $$ = nullptr;
                  YYERROR;
              }
            ;

value_expression : constant_expression { $$ = $1; }
                 ;

// An array initializer where an array value is expected: a return value, an
// argument or the value of an assignment.
array_value : array_initializer { $$ = $1; }
            | repeat_initializer { $$ = $1; }
            ;

// An element of an array initializer: a value, or a nested array for a row.
element_initializer : value_expression { $$ = $1; }
                    | array_initializer { $$ = $1; }
                    | repeat_initializer { $$ = $1; }
                    ;

repeat_initializer : LBRAC element_initializer SEMIC INT_LIT RBRAC {
                         std::size_t count = 0;
                         const bool ok = kriol_parse_array_size(*$4, @4.first_line, count);
                         delete $4;
                         if (!ok) { delete $2; YYERROR; }
                         auto n = new ast::ArrayRepeatExpr(std::unique_ptr<ast::Expr>($2), count);
                         n->LineNum = @$.first_line;
                         KRIOL_CHECK_DEPTH(n, @$.first_line);
                         $$ = n;
                     }
                   ;

array_initializer : LBRAC array_initializer_elements RBRAC { $$ = $2; }
                  ;

array_initializer_elements : element_initializer { auto n = new ast::ArrayLiteralExpr(); n->LineNum = @$.first_line; n->addElement(std::unique_ptr<ast::Expr>($1)); KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                           | array_initializer_elements COMMA element_initializer { static_cast<ast::ArrayLiteralExpr*>($1)->addElement(std::unique_ptr<ast::Expr>($3)); KRIOL_CHECK_DEPTH($1, @$.first_line); $$ = $1; }
                           ;

expression : assignment_expression { $$ = $1; }
           ;

constant_expression : logical_or_expressions { $$ = $1; }
                    ;

logical_or_expressions : logical_and_expressions { $$ = $1; }
                       | logical_or_expressions OR logical_and_expressions { auto n = new ast::BinExpr("||", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                       ;

logical_and_expressions : equality_expression { $$ = $1; }
                        | logical_and_expressions AND equality_expression { auto n = new ast::BinExpr("&&", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                        ;

equality_expression : relational_expression { $$ = $1; }
                    | equality_expression EQ relational_expression { auto n = new ast::BinExpr("==", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                    | equality_expression NE relational_expression { auto n = new ast::BinExpr("!=", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                    ;

relational_expression : bit_or_expression { $$ = $1; }
                      | relational_expression LT bit_or_expression { auto n = new ast::BinExpr("<", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                      | relational_expression GT bit_or_expression { auto n = new ast::BinExpr(">", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                      | relational_expression LE bit_or_expression { auto n = new ast::BinExpr("<=", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                      | relational_expression GE bit_or_expression { auto n = new ast::BinExpr(">=", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                      ;

bit_or_expression : bit_xor_expression { $$ = $1; }
                  | bit_or_expression BIT_OR bit_xor_expression { auto n = new ast::BinExpr("|", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                  ;

bit_xor_expression : bit_and_expression { $$ = $1; }
                   | bit_xor_expression BIT_XOR bit_and_expression { auto n = new ast::BinExpr("^", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                   ;

bit_and_expression : additive_expression { $$ = $1; }
                   | bit_and_expression BIT_AND additive_expression { auto n = new ast::BinExpr("&", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                   ;

additive_expression : multiplicative_expression { $$ = $1; }
                    | additive_expression PLUS multiplicative_expression { auto n = new ast::BinExpr("+", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                    | additive_expression MINUS multiplicative_expression { auto n = new ast::BinExpr("-", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                    ;

multiplicative_expression : unary_expression { $$ = $1; }
                          | multiplicative_expression MUL unary_expression { auto n = new ast::BinExpr("*", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                          | multiplicative_expression DIV unary_expression { auto n = new ast::BinExpr("/", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                          | multiplicative_expression MOD unary_expression { auto n = new ast::BinExpr("%", std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                          ;

unary_expression : primary_expression                          { $$ = $1; }
                 | NOT unary_expression                         { auto n = new ast::UnaryExpr("!", std::unique_ptr<ast::Expr>($2)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                 | SPIA unary_expression                         { auto n = new ast::UnaryExpr("spia", std::unique_ptr<ast::Expr>($2)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                 | LPAR type_specifier RPAR unary_expression    { auto n = new ast::CastExpr(Type::FromName(*$2), std::unique_ptr<ast::Expr>($4)); n->LineNum = @$.first_line; delete $2; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                 | BIT_NOT unary_expression                     { auto n = new ast::UnaryExpr("~", std::unique_ptr<ast::Expr>($2)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                 | MINUS unary_expression %prec UMINUS          { auto n = new ast::UnaryExpr("-", std::unique_ptr<ast::Expr>($2)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                 ;

primary_expression : postfix_expression { $$ = $1; }
                   ;

postfix_expression : primary_atom { $$ = $1; }
                   | postfix_expression LPAR argument_list RPAR { auto n = new ast::FunCallExpr(std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::FuncCallArgs>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                   | postfix_expression LPAR RPAR { auto n = new ast::FunCallExpr(std::unique_ptr<ast::Expr>($1), nullptr); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                   | postfix_expression LBRAC expression RBRAC { auto n = new ast::ArrayAccessExpr(std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                   | postfix_expression DOT IDENT { auto n = new ast::MemberAccessExpr(std::unique_ptr<ast::Expr>($1), *$3); n->LineNum = @$.first_line; delete $3; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                   ;

primary_atom : record_literal { $$ = $1; }
             | if_initializer_type_specifier COLONCOLON IDENT LPAR argument_list RPAR { auto n = new ast::TypeCallExpr(Type::FromName(*$1), *$3, std::unique_ptr<ast::FuncCallArgs>($5)); n->LineNum = @$.first_line; delete $1; delete $3; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
             | if_initializer_type_specifier COLONCOLON IDENT LPAR RPAR { auto n = new ast::TypeCallExpr(Type::FromName(*$1), *$3, nullptr); n->LineNum = @$.first_line; delete $1; delete $3; $$ = n; }
             | typed_array_initializer { $$ = $1; }
             | IDENT COLONCOLON IDENT { auto n = new ast::IdentExpr(*$3); n->Module = *$1; n->LineNum = @$.first_line; $$ = n; delete $1; delete $3; }
             | IDENT { auto n = new ast::IdentExpr(*$1); n->LineNum = @$.first_line; $$ = n; delete $1; }
             | constant { $$ = $1; }
             | LPAR expression RPAR { auto n = new ast::ParExpr(std::unique_ptr<ast::Expr>($2)); n->LineNum = @$.first_line; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
             ;

assignment_expression : constant_expression { $$ = $1; }
                      | primary_expression assignment_operator assignment_expression { auto n = new ast::AssignExpr(*$2, std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; delete $2; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                      | primary_expression assignment_operator array_value { auto n = new ast::AssignExpr(*$2, std::unique_ptr<ast::Expr>($1), std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; delete $2; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                      ;

assignment_operator : ASSIGN { $$ = new std::string("="); }
                    | PLUS_ASSIGN { $$ = new std::string("+="); }
                    | MINUS_ASSIGN { $$ = new std::string("-="); }
                    | MUL_ASSIGN { $$ = new std::string("*="); }
                    | DIV_ASSIGN { $$ = new std::string("/="); }
                    | MOD_ASSIGN { $$ = new std::string("%="); }
                    | AND_ASSIGN { $$ = new std::string("&="); }
                    | OR_ASSIGN { $$ = new std::string("|="); }
                    | XOR_ASSIGN { $$ = new std::string("^="); }
                    ;

function_declaration : FN declarator LPAR parameter_optional_list RPAR type_specifier compound_statement { auto n = new ast::FuncDeclSttmt(Type::FromName(*$6), *$2, std::unique_ptr<ast::FuncArgs>($4), std::unique_ptr<ast::BlockSttmt>($7)); n->LineNum = @$.first_line; $$ = n; delete $6; delete $2; }
                     | FN declarator LPAR parameter_optional_list RPAR type_specifier COLON TYPE_IDENT compound_statement { auto n = new ast::FuncDeclSttmt(Type::FromName(*$6), *$2, std::unique_ptr<ast::FuncArgs>($4), std::unique_ptr<ast::BlockSttmt>($9)); n->ErrorTypeName = *$8; n->LineNum = @$.first_line; $$ = n; delete $6; delete $2; delete $8; }
                     | FN declarator LPAR parameter_optional_list RPAR type_specifier array_dims compound_statement { auto n = new ast::FuncDeclSttmt(kriol_array_type(*$6, *$7), *$2, std::unique_ptr<ast::FuncArgs>($4), std::unique_ptr<ast::BlockSttmt>($8)); n->LineNum = @$.first_line; $$ = n; delete $6; delete $7; delete $2; }
                     | FN declarator LPAR parameter_optional_list RPAR type_specifier array_dims COLON TYPE_IDENT compound_statement { auto n = new ast::FuncDeclSttmt(kriol_array_type(*$6, *$7), *$2, std::unique_ptr<ast::FuncArgs>($4), std::unique_ptr<ast::BlockSttmt>($10)); n->ErrorTypeName = *$9; n->LineNum = @$.first_line; $$ = n; delete $6; delete $7; delete $2; delete $9; }
                     | FN declarator LPAR parameter_optional_list RPAR COLON TYPE_IDENT compound_statement { auto n = new ast::FuncDeclSttmt(Type::Void(), *$2, std::unique_ptr<ast::FuncArgs>($4), std::unique_ptr<ast::BlockSttmt>($8)); n->ErrorTypeName = *$7; n->LineNum = @$.first_line; $$ = n; delete $2; delete $7; }
                     | FN declarator LPAR parameter_optional_list RPAR compound_statement { auto n = new ast::FuncDeclSttmt(Type::Void(), *$2, std::unique_ptr<ast::FuncArgs>($4), std::unique_ptr<ast::BlockSttmt>($6)); n->LineNum = @$.first_line; $$ = n; delete $2; }
                     ;

molda_declaration : MOLDA TYPE_IDENT LCURLY molda_field_declarations RCURLY { $4->Name = *$2; $4->LineNum = @$.first_line; $$ = $4; delete $2; }
                  | MOLDA TYPE_IDENT LCURLY RCURLY { auto n = new ast::MoldaDeclSttmt(*$2); n->LineNum = @$.first_line; $$ = n; delete $2; }
                  | MOLDA IDENT LCURLY molda_field_declarations RCURLY { $4->Name = *$2; $4->LineNum = @$.first_line; $$ = $4; delete $2; }
                  | MOLDA IDENT LCURLY RCURLY { auto n = new ast::MoldaDeclSttmt(*$2); n->LineNum = @$.first_line; $$ = n; delete $2; }
                  ;

molda_field_declarations : molda_field_declaration { auto n = new ast::MoldaDeclSttmt(""); n->AddField(std::unique_ptr<ast::VarDeclSttmt>($1)); $$ = n; }
                         | molda_field_declarations molda_field_declaration { $1->AddField(std::unique_ptr<ast::VarDeclSttmt>($2)); $$ = $1; }
                         ;

molda_field_declaration : type_specifier declarator SEMIC { $$ = new ast::VarDeclSttmt(Type::FromName(*$1), *$2, nullptr); $$->LineNum = @$.first_line; delete $1; delete $2; }
                        | type_specifier array_dims declarator SEMIC { $$ = kriol_make_array_decl(*$1, *$2, *$3); $$->LineNum = @$.first_line; delete $1; delete $2; delete $3; }
                        ;

parameter_optional_list : parameter_list { $$ = $1; }
                        | %empty { $$ = new ast::FuncArgs(); }
                        ;

parameter_list : parameter_declaration { $$ = new ast::FuncArgs(); $$->AddArg(std::unique_ptr<ast::VarDeclSttmt>($1)); }
               | parameter_list COMMA parameter_declaration { $1->AddArg(std::unique_ptr<ast::VarDeclSttmt>($3)); $$ = $1; }
               ;

parameter_declaration : type_specifier declarator { $$ = new ast::VarDeclSttmt(Type::FromName(*$1), *$2, nullptr); $$->IsParam = true; $$->LineNum = @$.first_line; delete $1; delete $2; }
                      | type_specifier array_dims declarator { $$ = kriol_make_array_decl(*$1, *$2, *$3); $$->IsParam = true; $$->LineNum = @$.first_line; delete $1; delete $2; delete $3; }
                      ;

argument_list : argument_list COMMA expression { $1->AddArg(std::unique_ptr<ast::Expr>($3)); $$ = $1; }
              | argument_list COMMA array_value { $1->AddArg(std::unique_ptr<ast::Expr>($3)); $$ = $1; }
              | expression { $$ = new ast::FuncCallArgs(); $$->AddArg(std::unique_ptr<ast::Expr>($1)); }
              | array_value { $$ = new ast::FuncCallArgs(); $$->AddArg(std::unique_ptr<ast::Expr>($1)); }
              ;

statements : statements statement { $1->AddSttmt(std::unique_ptr<ast::Sttmt>($2)); $$ = $1; }
           | statement { $$ = new ast::BlockSttmt(); $$->AddSttmt(std::unique_ptr<ast::Sttmt>($1)); }
           ;

statement : expression_statement { $$ = $1; }
          | compound_statement { $$ = $1; }
          | selection_statement { $$ = $1; }
          | iteration_statement { $$ = $1; }
          | jump_statement { $$ = $1; }
          | function_declaration { $$ = $1; }
          | molda_declaration { $$ = $1; }
          | declaration { $$ = $1; }
          | import_statement { $$ = $1; }
          | spia_statement { $$ = $1; }
          | error SEMIC { $$ = nullptr; }
          ;

import_statement : IMPRISTAN IDENT SEMIC { auto n = new ast::ImportSttmt(*$2); n->LineNum = @$.first_line; $$ = n; delete $2; }
                 ;

expression_statement : expression SEMIC { $$ = new ast::ExprSttmt(std::unique_ptr<ast::Expr>($1)); $$->LineNum = @$.first_line; }
                     | SEMIC { $$ = new ast::ExprSttmt(nullptr); $$->LineNum = @$.first_line; }
                     ;

compound_statement : LCURLY statements RCURLY { $$ = $2; $$->UseBrackets(); }
                   | LCURLY RCURLY { $$ = new ast::BlockSttmt(); $$->UseBrackets(); }
                   ;

selection_statement : SI if_initializer expression compound_statement { auto n = new ast::IfSttmt(std::unique_ptr<ast::Sttmt>($2), std::unique_ptr<ast::Expr>($3), std::unique_ptr<ast::BlockSttmt>($4), nullptr); n->LineNum = @$.first_line; $$ = n; }
                    | SI if_initializer expression compound_statement SINON else_then { auto n = new ast::IfSttmt(std::unique_ptr<ast::Sttmt>($2), std::unique_ptr<ast::Expr>($3), std::unique_ptr<ast::BlockSttmt>($4), std::unique_ptr<ast::BlockSttmt>($6)); n->LineNum = @$.first_line; $$ = n; }
                    | SI LPAR if_initializer expression RPAR compound_statement { auto n = new ast::IfSttmt(std::unique_ptr<ast::Sttmt>($3), std::unique_ptr<ast::Expr>($4), std::unique_ptr<ast::BlockSttmt>($6), nullptr); n->LineNum = @$.first_line; $$ = n; }
                    | SI LPAR if_initializer expression RPAR compound_statement SINON else_then { auto n = new ast::IfSttmt(std::unique_ptr<ast::Sttmt>($3), std::unique_ptr<ast::Expr>($4), std::unique_ptr<ast::BlockSttmt>($6), std::unique_ptr<ast::BlockSttmt>($8)); n->LineNum = @$.first_line; $$ = n; }
                    | SI expression compound_statement { auto n = new ast::IfSttmt(nullptr, std::unique_ptr<ast::Expr>($2), std::unique_ptr<ast::BlockSttmt>($3), nullptr); n->LineNum = @$.first_line; $$ = n; }
                    | SI expression compound_statement SINON else_then { auto n = new ast::IfSttmt(nullptr, std::unique_ptr<ast::Expr>($2), std::unique_ptr<ast::BlockSttmt>($3), std::unique_ptr<ast::BlockSttmt>($5)); n->LineNum = @$.first_line; $$ = n; }
                    ;

if_initializer : if_initializer_type_specifier declarator ASSIGN initializer SEMIC { auto d = new ast::VarDeclSttmt(Type::FromName(*$1), *$2, std::unique_ptr<ast::Expr>($4)); d->LineNum = @$.first_line; $$ = d; delete $1; delete $2; }
               | if_initializer_type_specifier array_dims declarator ASSIGN initializer SEMIC { auto d = kriol_make_array_decl(*$1, *$2, *$3); d->Value = std::unique_ptr<ast::Expr>($5); d->LineNum = @$.first_line; $$ = d; delete $1; delete $2; delete $3; }
               ;

if_initializer_type_specifier : TYPE_NUM { $$ = $1; }
                              | TYPE_BOOL { $$ = $1; }
                              | TYPE_INT { $$ = $1; }
                              | TYPE_TEXTU { $$ = $1; }
                              | TYPE_PRIMITIVE { $$ = $1; }
                              ;

else_then : compound_statement { $$ = $1; }
          | selection_statement { $$ = new ast::BlockSttmt(); $$->AddSttmt(std::unique_ptr<ast::Sttmt>($1)); }
          ;

spia_statement : SPIA compound_statement oops_binding compound_statement { auto n = new ast::SpiaSttmt(std::unique_ptr<ast::BlockSttmt>($2), *$3, std::unique_ptr<ast::BlockSttmt>($4), nullptr); n->LineNum = @$.first_line; $$ = n; delete $3; }
               | SPIA compound_statement oops_binding compound_statement SEMPRI compound_statement { auto n = new ast::SpiaSttmt(std::unique_ptr<ast::BlockSttmt>($2), *$3, std::unique_ptr<ast::BlockSttmt>($4), std::unique_ptr<ast::BlockSttmt>($6)); n->LineNum = @$.first_line; $$ = n; delete $3; }
               | SPIA compound_statement SEMPRI compound_statement { auto n = new ast::SpiaSttmt(std::unique_ptr<ast::BlockSttmt>($2), "", nullptr, std::unique_ptr<ast::BlockSttmt>($4)); n->LineNum = @$.first_line; $$ = n; }
               ;

oops_binding : OOPS IDENT { $$ = $2; }
             | OOPS LPAR IDENT RPAR { $$ = $3; }
             ;

iteration_statement : NKUANTU expression compound_statement { auto n = new ast::WhileSttmt(std::unique_ptr<ast::Expr>($2), std::unique_ptr<ast::BlockSttmt>($3)); n->LineNum = @$.first_line; $$ = n; }
                    | PA control_initializer_statement SEMIC expression SEMIC expression compound_statement { auto n = new ast::ForSttmt(std::unique_ptr<ast::Sttmt>($2), std::unique_ptr<ast::Expr>($4), std::unique_ptr<ast::Expr>($6), std::unique_ptr<ast::BlockSttmt>($7)); n->LineNum = @$.first_line; $$ = n; }
                    | PA control_initializer_statement SEMIC expression compound_statement { auto n = new ast::ForSttmt(std::unique_ptr<ast::Sttmt>($2), std::unique_ptr<ast::Expr>($4), nullptr, std::unique_ptr<ast::BlockSttmt>($5)); n->LineNum = @$.first_line; $$ = n; }
                    | PA LPAR control_initializer_statement SEMIC expression SEMIC expression RPAR compound_statement { auto n = new ast::ForSttmt(std::unique_ptr<ast::Sttmt>($3), std::unique_ptr<ast::Expr>($5), std::unique_ptr<ast::Expr>($7), std::unique_ptr<ast::BlockSttmt>($9)); n->LineNum = @$.first_line; $$ = n; }
                    | PA LPAR control_initializer_statement SEMIC expression RPAR compound_statement { auto n = new ast::ForSttmt(std::unique_ptr<ast::Sttmt>($3), std::unique_ptr<ast::Expr>($5), nullptr, std::unique_ptr<ast::BlockSttmt>($7)); n->LineNum = @$.first_line; $$ = n; }
                    ;

jump_statement : KEBRA SEMIC { auto n = new ast::JumpSttmt("kebra"); n->LineNum = @$.first_line; $$ = n; }
               | CONTINUA SEMIC { auto n = new ast::JumpSttmt("kontinua"); n->LineNum = @$.first_line; $$ = n; }
               | DIVOLVI expression SEMIC { auto n = new ast::ReturnSttmt(std::unique_ptr<ast::Expr>($2)); n->LineNum = @$.first_line; $$ = n; }
               | DIVOLVI array_value SEMIC { auto n = new ast::ReturnSttmt(std::unique_ptr<ast::Expr>($2)); n->LineNum = @$.first_line; $$ = n; }
               | LANSA expression SEMIC { auto n = new ast::ReturnSttmt(std::unique_ptr<ast::Expr>($2)); n->Throws = true; n->LineNum = @$.first_line; $$ = n; }
               | DIVOLVI SEMIC { auto n = new ast::ReturnSttmt(nullptr); n->LineNum = @$.first_line; $$ = n; }
               ;

record_literal : molda_name LCURLY record_field_initializers RCURLY { auto* n = static_cast<ast::RecordLiteralExpr*>($3); n->TypeName = *$1; n->LineNum = @$.first_line; $$ = n; delete $1; }
               | molda_name LCURLY RCURLY { auto n = new ast::RecordLiteralExpr(*$1); n->LineNum = @$.first_line; $$ = n; delete $1; }
               ;

typed_array_initializer : LPAR if_initializer_type_specifier LBRAC RBRAC RPAR array_initializer { auto* lit = static_cast<ast::ArrayLiteralExpr*>($6); lit->SetExplicitElementType(Type::FromName(*$2)); lit->LineNum = @$.first_line; $$ = lit; delete $2; }
                        | LPAR molda_name LBRAC RBRAC RPAR array_initializer { auto* lit = static_cast<ast::ArrayLiteralExpr*>($6); lit->SetExplicitElementType(Type::FromName(*$2)); lit->LineNum = @$.first_line; $$ = lit; delete $2; }
                        ;

record_field_initializers : IDENT ASSIGN initializer { auto n = new ast::RecordLiteralExpr(""); n->AddField(*$1, std::unique_ptr<ast::Expr>($3)); n->LineNum = @$.first_line; delete $1; KRIOL_CHECK_DEPTH(n, @$.first_line); $$ = n; }
                          | record_field_initializers COMMA IDENT ASSIGN initializer { static_cast<ast::RecordLiteralExpr*>($1)->AddField(*$3, std::unique_ptr<ast::Expr>($5)); delete $3; KRIOL_CHECK_DEPTH($1, @$.first_line); $$ = $1; }
                          ;
%%

// Syntax errors are reported by yyreport_syntax_error; this is only called
// when the parser stack is full.
void yyerror(kriol::ast::BlockSttmt** Program, const char* err) {
    const std::string message = std::string(err) == "memory exhausted"
        ? "o código tem demasiados blocos encadeados"
        : err;
    kriol::cli::ReportParseError(yylloc.first_line, message);
}

// How a token is named in a syntax error: keywords and punctuation between
// quotes, the other tokens by what they are.
static std::string kriol_describe_symbol(yysymbol_kind_t symbol) {
    switch (symbol) {
        case YYSYMBOL_YYEOF:        return "o fim do código";
        case YYSYMBOL_YYUNDEF:      return "um símbolo inválido";
        case YYSYMBOL_IDENT:        return "um nome";
        case YYSYMBOL_TYPE_IDENT:   return "o nome de um molde";
        case YYSYMBOL_STR_LIT:      return "um texto";
        case YYSYMBOL_INT_LIT:      return "um número inteiro";
        case YYSYMBOL_FLOAT_LIT:    return "um número real";
        case YYSYMBOL_BOOL_LIT:     return "'sin' ou 'nau'";
        case YYSYMBOL_FSTR_START:   return "um texto interpolado";
        case YYSYMBOL_FSTR_TEXT:    return "texto";
        case YYSYMBOL_FSTR_END:     return "o fim do texto interpolado";
        case YYSYMBOL_FSTR_LBRACE:  return "'{'";
        case YYSYMBOL_FSTR_RBRACE:  return "'}'";
        case YYSYMBOL_TYPE_NUM:
        case YYSYMBOL_TYPE_BOOL:
        case YYSYMBOL_TYPE_INT:
        case YYSYMBOL_TYPE_TEXTU:
        case YYSYMBOL_TYPE_PRIMITIVE: return "um tipo";
        default: break;
    }
    std::string name = yysymbol_name(symbol);
    if (name.size() >= 2 && name.front() == '"' && name.back() == '"')
        name = name.substr(1, name.size() - 2);
    return "'" + name + "'";
}

static int kriol_previous_token_line = 0;
static int kriol_token_line = 0;

// Tokens read since the name 'tenta', or -1. A syntax error just after it is
// most likely a 'tenta f()' from before 'spia' replaced 'tenta'.
static int kriol_tokens_since_tenta = -1;

static void kriol_track_tenta(int token) {
    if (token == IDENT && *yylval.string == "tenta")
        kriol_tokens_since_tenta = 0;
    else if (token == YYEOF)
        kriol_tokens_since_tenta = -1;
    else if (kriol_tokens_since_tenta >= 0)
        ++kriol_tokens_since_tenta;
}

static bool kriol_error_follows_tenta() {
    return kriol_tokens_since_tenta == 1 || kriol_tokens_since_tenta == 2;
}

void kriol_parser_reset_state(void) {
    kriol_previous_token_line = 0;
    kriol_token_line = 0;
    kriol_tokens_since_tenta = -1;
    yylloc = {1, 1, 1, 1};
}

#undef yylex
static int kriol_lex() {
    const int token = yylex();
    kriol_previous_token_line = kriol_token_line;
    kriol_token_line = yylloc.last_line;
    kriol_track_tenta(token);
    return token;
}

static int yyreport_syntax_error(const yypcontext_t* context, kriol::ast::BlockSttmt** Program) {
    (void) Program;
    // An unclosed text or comment already explains what follows it.
    if (kriol::cli::HasParseErrors())
        return 0;

    yysymbol_kind_t expected[YYNTOKENS];
    const int count = std::max(yypcontext_expected_tokens(context, expected, YYNTOKENS), 0);
    const auto expects = [&](yysymbol_kind_t symbol) {
        return std::find(expected, expected + count, symbol) != expected + count;
    };
    const yysymbol_kind_t found = yypcontext_token(context);
    const int line = yypcontext_location(context)->first_line;

    if (found == YYSYMBOL_LCURLY && expects(YYSYMBOL_RPAR)) {
        kriol::cli::ReportParseError(line, "falta ')' antes de '{'");
        return 0;
    }

    // 'spia' replaced both 'tenta f()' and 'f() sinon valor'.
    if (kriol_error_follows_tenta()) {
        kriol::cli::ReportParseError(line, "'tenta' já não existe; para passar o erro de uma chamada "
            "a quem a chamou usa 'spia', como em 'spia f()'");
        return 0;
    }
    if (found == YYSYMBOL_SINON && !expects(YYSYMBOL_IDENT)) {
        kriol::cli::ReportParseError(line, "'sinon' só pode vir depois do bloco de um 'si'; para tratar "
            "o erro de uma chamada usa 'spia { ... } oops (err) { ... }'");
        return 0;
    }

    // A statement that ends without ';' is noticed only at the next line.
    if (expects(YYSYMBOL_SEMIC) && found != YYSYMBOL_YYEOF && kriol_previous_token_line > 0
            && kriol_previous_token_line < line) {
        kriol::cli::ReportParseError(kriol_previous_token_line, "falta ';' no fim desta linha");
        return 0;
    }

    // A keyword where a name is expected, such as 'fn si()'.
    static const yysymbol_kind_t keywords[] = {
        YYSYMBOL_FN, YYSYMBOL_MOLDA, YYSYMBOL_SI, YYSYMBOL_SINON, YYSYMBOL_PA, YYSYMBOL_NKUANTU,
        YYSYMBOL_KEBRA, YYSYMBOL_CONTINUA, YYSYMBOL_DIVOLVI, YYSYMBOL_LANSA,
        YYSYMBOL_IMPRISTAN, YYSYMBOL_SPIA, YYSYMBOL_OOPS, YYSYMBOL_SEMPRI,
    };
    if (expects(YYSYMBOL_IDENT) && std::find(std::begin(keywords), std::end(keywords), found) != std::end(keywords)) {
        kriol::cli::ReportParseError(line, kriol_describe_symbol(found)
            + " é uma palavra reservada do Kriol e não pode ser usada como nome");
        return 0;
    }
    if (found == YYSYMBOL_FSTR_RBRACE) {
        kriol::cli::ReportParseError(line, "falta um valor dentro de {} no texto interpolado, como em f\"{x}\"");
        return 0;
    }

    std::string message;
    if (found == YYSYMBOL_YYEOF)
        message = std::string("o código termina antes do esperado")
            + (expects(YYSYMBOL_RCURLY) ? "; falta fechar um bloco com '}'"
               : expects(YYSYMBOL_SEMIC) ? "; falta ';'" : "");
    else
        message = "não se esperava " + kriol_describe_symbol(found) + " aqui";

    // Past a few alternatives the list stops helping.
    if (found != YYSYMBOL_YYEOF && count > 0 && count <= 4) {
        message += "; esperava-se ";
        for (int i = 0; i < count; ++i) {
            if (i > 0) message += i + 1 == count ? " ou " : ", ";
            message += kriol_describe_symbol(expected[i]);
        }
    }
    kriol::cli::ReportParseError(line, message);
    return 0;
}
