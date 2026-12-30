module cherry.core.juice.syntax;

/*
 * The shape of the markup: what a juice file is made of, before anything has
 * read one.
 *
 * The vocabulary the lexer produces and the parser hands out -- a value with
 * its kind and its source spelling, the operators an expression can contain,
 * the events a walk over a document reports, and the error any of them raises.
 * Nothing here reads a file, and nothing here knows what the markup will be
 * turned into.
 *
 * NamedCharacterEntities deserves one note, because something else leans on
 * it: every entry is spelled with D's own entity syntax, so the table cannot
 * hold anything D does not already understand.  That is what makes it safe for
 * the translator to pass a string's lexeme straight through into generated
 * code -- see translator.d.
 */

import std.conv : text;
import std.exception;
import std.range;

enum dchar[string] NamedCharacterEntities = 
[
    "quot": '\&quot;',
    "amp":  '\&amp;',
    "lt":   '\&lt;',
    "gt":   '\&gt;'
];

class JUICEException : Exception
{
    this(string file, uint line, string message) pure @safe
    {
        if (line)
            super(text(file, '(', line, "): ", message));
        else
            super(text(file, ": ", message));
    }
}

enum Operator : uint
{
    nop = 0,
    objectName,
    ternaryIf,
    ternaryElse,
    or,
    and,
    xor,
    bitwiseAnd,
    bitwiseOr,
    equal,
    notEqual,
    less,
    lessOrEqual,
    greater,
    greaterOrEqual,
    unordered,
    unorderedOrEqual,
    lessOrGreater,
    lessGreaterOrEqual,
    unorderedLessOrEqual,
    unorderedOrLess,
    unorderedGreaterOrEqual,
    unorderedOrGreater,
    leftShift,
    rightShift,
    unsignedRightShift,
    add,
    sub,
    concat,
    mul,
    div,
    mod,
    unaryPlus,
    unaryMinus,
    not
}

static immutable string[35] Operators = ["", "=>", "?", ":", "||", "&&", "^", "&", "|", "==", "!=", "<", "<=", 
                                         ">", ">=", "!<>=", "!<>", "<>", "<>=", "!>", "!>=", "!<", "!<=", 
                                         "<<", ">>", ">>>", "+", "-", "~", "*", "/", "%", "+", "-", "!"];

struct ValueToken 
{
    enum Type 
    {
        undefined,
        integerLiteral,
        floatLiteral,
        stringLiteral,
        operator,
        identifier,
        binding,
        doubleBinding,
        expressionBinding,
        expression,
        _true,
        _false,
        _null
    }

    union Store
    {
        long         _int;
        real         _real;
        string       _string;
    }

    this(string file, uint line, Type type, string text = null)
    {
        _file = file;
        _line = line;
        _type = type;

        if (type == Type.identifier ||
            type == Type.binding ||
            type == Type.doubleBinding)
        {
            _data._string = text;
            _names = [Name(0, text.length)];
        }
        else 
            _text = text;
    }

    this(string file, uint line, Operator op)
    {
        this(file, line, Type.operator);
        _data._int = op;
    }

    this(string file, uint line, string text, long value)
    {
        this(file, line, Type.integerLiteral, text);
        _data._int = value;
    }

    this(string file, uint line, string text, real value)
    {
        this(file, line, Type.floatLiteral, text);
        _data._real = value;
    }

    this(string file, uint line, string text, string value)
    {
        this(file, line, Type.stringLiteral, text);
        _data._string = value;
    }

    this(string file, uint line, ValueToken[] expression)
    {
        this(file, line, Type.expression);
        _expression = expression;
    }

    T get(T)() const
    {
        static if (is(T == byte)  || is(T == ubyte)  ||
                   is(T == short) || is(T == ushort) ||
                   is(T == int)   || is(T == uint)   ||
                   is(T == long)  || is(T == ulong))
        {
            import std.traits : Signed, Unsigned;

            if (_type == Type.integerLiteral &&
                _data._int >= (Signed!T).min && 
                _data._int <= (Unsigned!T).max)
            {
                return cast(T)(_data._int);
            }
            else if (_type == Type._true)
            {
                return 1;
            }
            else if (_type == Type._false ||
                     _type == Type._null)
            {
                return 0;
            }
            else
                conversionError(typeid(T).toString);

            return 0;
        }
        else static if (is(T == char)  ||
                        is(T == wchar) ||
                        is(T == dchar))
        {
            if (_type == Type.integerLiteral &&
                _data._int >= T.min &&
                _data._int <= T.max)
            {
                return cast(T)(_data._int);
            }
            else if (_type == Type._true)
            {
                return 1;
            }
            else if (_type == Type._false ||
                     _type == Type._null)
            {
                return 0;
            }
            else
                conversionError(typeid(T).toString);

            return '\0';
        }
        else static if (is(T == double) || 
                        is(T == float) || 
                        is(T == real))
        {
            if (_type == Type.integerLiteral)
            {
                return _data._int;
            }
            else if (_type == Type.floatLiteral)
            {
                return _data._real;
            }
            else if (_type == Type._true)
            {
                return 1;
            }
            else if (_type == Type._false ||
                     _type == Type._null)
            {
                return 0;
            }
            else
                conversionError(typeid(T).toString);

            return 0;
        }
        else static if (is(T == string))
        {
            if (_type == Type.stringLiteral ||
                _type == Type.identifier ||
                _type == Type.doubleBinding ||
                _type == Type.binding)
            {
                return _data._string;
            }
            else if (_type == Type._null)
            {
                return null;
            }
            else
                conversionError("string");

            return null;
        }
        else static if (is(T == bool))
        {
            if (_type == Type._true ||
                _type == Type._false)
            {
                return (_type == Type._true);
            }
            else if (_type == Type.integerLiteral)
            {
                return _data._int != 0;
            }
            else if (_type == Type.floatLiteral)
            {
                return _data._real != 0;
            }
            else
                conversionError("bool");

            return false;
        }
        else static if (is(T == Operator))
        {
            if (_type == Type.operator &&
                _data._int >= Operator.nop &&
                _data._int <= Operator.not)
            {
                return cast(Operator)(_data._int);
            }
            else
                conversionError("Operator");

            return Operator.nop;
        }
    }

    @property const(ValueToken[]) expression() const
    {
        assert(_type == Type.expression || _type == Type.expressionBinding);
        return _expression;
    }

   /*
    * The same parts, mutable, for the parser that is still assembling them.
    *
    * Package-visible rather than public: an expression is finished by the time
    * anybody outside looks at it, and const above says so.  The parser needs to
    * take a part back out -- an expression that collapsed to one token is that
    * token -- and a const copy cannot be assigned to a token it owns.
    */
    package @property ref ValueToken[] parts() return
    {
        return _expression;
    }

    /// Where a name stands in the text.
    static struct Name
    {
        size_t start;
        size_t length;
    }

   /**
    * The names in the text of a binding, in order: `person.name` is one.  What
    * else there is in it are operators and literals.
    */
    @property const(Name)[] names() const pure @safe nothrow
    {
        return _names;
    }

    /// ditto, for the parser
    package @property void names(Name[] value) pure @safe nothrow
    {
        _names = value;
    }

    void addToExpr(ValueToken part)
    in {
        assert(_type == Type.expression || _type == Type.expressionBinding);
        assert(part._type != Type.expression);
        assert(part._type != Type.expressionBinding);
        assert(part._type != Type.doubleBinding);
        assert(part._type != Type.binding);
        assert(part._type != Type.undefined);
    }
    do {
        if (part._type == Type.operator &&
            _expression.length > 0)
        {
            if (part._data._int == Operator.unaryMinus)
            {
                if (_expression[$ - 1]._type == Type.integerLiteral)
                {
                    if (_expression[$ - 1]._data._int >= 0)
                        _expression[$ - 1]._data._int = -(_expression[$ - 1]._data._int);
                    else
                    {
                        _expression[$ - 1]._type = Type.floatLiteral;
                        _expression[$ - 1]._data._real = -cast(ulong)(_expression[$ - 1]._data._int);                        
                    }

                    return;
                }
                else if (_expression[$ - 1]._type == Type.floatLiteral)
                {
                    _expression[$ - 1]._data._real = -(_expression[$ - 1]._data._real);
                    return;
                }
            }
            else if (part._data._int == Operator.not)
            {
                if (_expression[$ - 1]._type == Type.integerLiteral)
                {
                    _expression[$ - 1]._data._int = !_expression[$ - 1]._data._int;
                    return;
                }
                else if (_expression[$ - 1]._type == Type.floatLiteral)
                {
                    _expression[$ - 1]._data._real = !_expression[$ - 1]._data._real;
                    return;
                }
            }
            else if (part._data._int == Operator.unaryPlus)
            {
                return;
            }
        }
        
        _expression ~= part;
    }

    @property string file() const pure @safe nothrow 
    {
        return _file;
    }

    @property uint line() const pure @safe nothrow 
    {
        return _line;
    }

    @property string text() const pure nothrow 
    {
        switch (_type)
        {
            case Type._true:
                return "true";

            case Type._false:
                return "false";

            case Type._null:
                return "null";

            case Type.identifier:
            case Type.binding:
            case Type.doubleBinding:
                return _data._string;

            case Type.operator:
                return Operators[cast(Operator)(_data._int)];

            default:
                return _text;
        }
    }

    @property void text(string value) pure nothrow 
    {
        _text = value;
    }

    @property Type type() const pure @safe nothrow 
    {
        return _type;
    }

private:
    uint   _line;
    string _file;
    string _text;
    Store  _data;

    // Outside the union on purpose: an expression is built by appending, and
    // CTFE refuses to write through an overlapped field -- so kept here it
    // could not be built at compile time at all, which is where the markup is
    // read.  The cost is a slice per token, all of them parse-time objects.
    ValueToken[] _expression;
    Name[] _names;
    Type   _type;

    void conversionError(string type) const
    {
        throw new JUICEException(_file, _line, "cannot implicitly convert this value to " ~ type);
    }
}

unittest 
{
    import std.math : round;

    // stringLiteral value test
    ValueToken v = ValueToken(__FILE__, __LINE__, "1000", 1000);
    assert(v.text == "1000");
    assert(v.type == ValueToken.Type.integerLiteral);
    assert(v.get!int == 1000);
    assert(round(v.get!double) == 1000);
    assertThrown!JUICEException(v.get!byte);

    // Double value test
    v = ValueToken(__FILE__, __LINE__, "25.5", 25.5);
    assert(v.type == ValueToken.Type.floatLiteral);
    assert(v.get!double == 25.5);
    assertThrown!JUICEException(v.get!string);

    // stringLiteral value test
    v = ValueToken(__FILE__, __LINE__, `"Hello"`, "Hello");
    assert(v.text == `"Hello"`);
    assert(v.type == ValueToken.Type.stringLiteral);
    assert(v.get!string == "Hello");
    assertThrown!JUICEException(v.get!bool);

    // characterLiteral value test
    v = ValueToken(__FILE__, __LINE__, `'\U0001F632'`, '\U0001F632');
    assert(v.text == `'\U0001F632'`);
    assert(v.type == ValueToken.Type.integerLiteral);
    assert(v.get!dchar == '\U0001F632');
    assertThrown!JUICEException(v.get!char);

    // Bool value test
    v = ValueToken(__FILE__, __LINE__, ValueToken.Type._true);
    assert(v.text == "true");
    assert(v.get!bool == true);
    assert(v.get!int == 1);
    v = ValueToken(__FILE__, __LINE__, ValueToken.Type._false);
    assert(v.get!bool == false);
}

enum ParserEvent 
{
    ready,
    startObject,
    endObject,
    startVersionBlock,
    endVersionBlock,
    property,
    key,
    value,
    startArray,
    endArray,
    end
}
