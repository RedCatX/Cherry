module cherry.core.juice.parser;

/*
 * Reading a juice document: the lexer and the event parser.
 *
 * One type does both, deliberately.  Lexing and parsing share a cursor, a line
 * count and a stack of what is still open, and splitting them would mean
 * handing all three across a seam on every token.  What comes out is a stream
 * of events -- an object started, a property named, a value read -- pulled one
 * at a time by whoever is reading.
 *
 * **The largest module in the framework, and it stays one file.** The size is
 * in a single type; dividing the file without dividing the type would move
 * braces and nothing else.
 *
 * It knows nothing about D and nothing about the property system: it reads
 * text and reports what it found.  The imports say as much -- phobos and the
 * vocabulary next door, and nothing from the framework.
 */

import std.algorithm;
import std.exception;
import std.range;
import std.traits;
import std.ascii : isAlpha, isAlphaNum, isDigit, isHexDigit, toUpper, toLower;
import std.typecons;
import std.conv : text;

import cherry.core.juice.syntax;

/*

Cherry.UI.Form => Form1 {
    Title: "Form1",
    Width: 640,
    Height: 480,
    Content: Cherry.Panels.Canvas => Canvas1 {
        Controls: [
            Cherry.UI.Button => Button1 {
                Left: 46,
                Top: 24,
                Content: "Button",
                Default: true
            },
            Cherry.UI.TextBox => TextBox1 {
                Top: 24,
                Left: 81,
                Multiline: true,
                Text: "TextBox",
                Font: {
                    Face: "Comic Sans",
                    Weight: FontWeight.bolder,
                    Size: 24
                }
            },
            Cherry.UI.Rectangle => Rectangle1 {
                Left: 46,
                Top: 54,
                Width: 100,
                Height: 100
            }
        ]
    }
}

*/

struct Parser(T) 
{
    @disable this();

    this(string text, uint line, string file)
    {
        _line = line;
        _eventLine = line;
        _file = file;
        _text = text;
        _evt = ParserEvent.ready;
    }

    void next()
    {
        Node.Type type;

        bool isObject() { return topNode().type == Node.Type.object; } 
        bool isProperty() { return topNode().type == Node.Type.property; }
        bool isArray() { return topNode().type == Node.Type.array; }
        bool isDictionary() { return topNode().type == Node.Type.dictionary; }

        final switch (_evt) 
        {
            case ParserEvent.ready:
                skipWhitespace();
                if (_text.empty)
                    _evt = ParserEvent.end;
                else
                    doModule();
                break;

            case ParserEvent.startVersionBlock:
            case ParserEvent.startObject:
                if (testToken(Token.Type.rightBrace)) 
                {
                    _evt = ParserEvent.endObject;
                    _leftBraceCount--;
                }
                else
                    doMember();
                break;

            case ParserEvent.property:
                _value = ValueToken();
                doPropertyValue();
                break;

            case ParserEvent.key:
                _value = ValueToken();
                doValue();
                break;
            
            case ParserEvent.value:
            case ParserEvent.endVersionBlock:
            case ParserEvent.endObject:
            case ParserEvent.endArray:
                type = topNode().type;
                if (isArray() ||
                    isDictionary())
                {
                    if (testToken(Token.Type.comma))
                    {
                        _value = ValueToken();
                        doValue();

                        if (type == Node.Type.dictionary)
                        {
                            if (_evt == ParserEvent.value)
                            {
                                _evt = ParserEvent.key;
                            }
                            else
                                doError("Expression expected but found object definition");

                            checkToken(Token.Type.colon);
                        }
                    }
                    else 
                    {
                        checkToken(Token.Type.rightSquareBracket, "`,` or `]`");
                        popNode();
                        _evt = ParserEvent.endArray;
                    }
                }
                else
                {
                    popNode();
                    if (_stack.empty())
                    {
                        // A document is one object.  Whatever follows it is
                        // most likely the rest of an object that a stray brace
                        // closed too early, so it is refused, not dropped.
                        if (peekToken().type != Token.Type.eof)
                            expected(peekToken().line, "end of file", peekToken().str);

                        _evt = ParserEvent.end;
                    }
                    else
                    {
                        if (isProperty())
                            popNode();

                        // No comma is needed after the brace that closes a
                        // member: what may come next begins with a name, and
                        // a name cannot carry on what the brace has ended.  An
                        // array keeps its commas, and so does every value that
                        // ends in something else.
                        immutable closed = (type == Node.Type.object ||
                                            type == Node.Type.versionBlock) &&
                                           !isArray() && !isDictionary() &&
                                           peekToken().type != Token.Type.eof;

                        if (testToken(Token.Type.comma) || closed)
                        {
                            if (testToken(Token.Type.rightBrace))
                            {
                                _evt = isObject() 
                                    ? ParserEvent.endObject 
                                    : ParserEvent.endVersionBlock;

                                _leftBraceCount--;
                            }
                            else if (testToken(Token.Type.rightSquareBracket))
                            {
                                if (isArray() || 
                                    isDictionary())
                                {
                                    popNode();
                                    _evt = ParserEvent.endArray;
                                }
                                else
                                    expected(_curToken.line, "`}`", "`]`");
                            }
                            else 
                            {
                                if (isArray())
                                {
                                    _value = ValueToken();
                                    doValue();
                                }
                                else if (isDictionary())
                                {
                                    _value = ValueToken();
                                    _eventLine = peekToken().line;
                                    doExpression();
                                    checkToken(Token.Type.colon);
                                    _evt = ParserEvent.key;
                                }
                                else
                                    doMember();
                            }
                        }
                        else if (testToken(Token.Type.rightBrace))
                        {
                            _evt = isObject() 
                                ? ParserEvent.endObject 
                                : ParserEvent.endVersionBlock;

                            _leftBraceCount--;
                        }
                        else if (testToken(Token.Type.rightSquareBracket))
                        {
                            if (isArray() ||
                                isDictionary())
                            {
                                popNode();
                                _evt = ParserEvent.endArray;
                            }
                            else
                                expected(_curToken.line, "`}`", "`]`");
                        }
                        else if (_text.empty && _leftBraceCount == 0)
                        {
                            _evt = ParserEvent.endObject;
                        }
                        else
                            expected(peekToken().line,
                                     isArray() || isDictionary() ? "`,` or `]`" : "`,` or `}`",
                                     peekToken().str);
                    } 
                }
                break;

            case ParserEvent.startArray:
                // Nothing in it, and so nothing to tell an array from a
                // dictionary by either.
                if (testToken(Token.Type.rightSquareBracket))
                {
                    popNode();
                    _evt = ParserEvent.endArray;
                    break;
                }

                doValue();
                if (testToken(Token.Type.colon)) 
                {
                    if (_evt == ParserEvent.value)
                    {
                        _evt = ParserEvent.key;
                        topNode().type = Node.Type.dictionary;
                    }
                    else
                        expected(peekToken().line, "`,`");
                }
                break;

            case ParserEvent.end:
                break;
        }

        // What closes is reported where its bracket stands, and that bracket
        // is the last thing read.  Everything else notes its line on the way
        // in, because by now more than its first token may have been read.
        if (_evt == ParserEvent.endObject ||
            _evt == ParserEvent.endArray ||
            _evt == ParserEvent.endVersionBlock)
        {
            _eventLine = _curToken.line;
        }
    }

    /// A second parser that goes on from here by itself, for a look ahead.
    @property Parser save()
    {
        auto copy = this;
        copy._stack = _stack.dup;
        return copy;
    }

    @property ParserEvent event() const pure @safe nothrow 
    {
        return _evt;
    }

    @property string objectName() const pure @safe nothrow 
    {
        return findLastNodeByType(Node.Type.object).first;
    }

    @property string objectType() const pure @safe nothrow 
    {
        return findLastNodeByType(Node.Type.object).second;
    }

    @property string versionStr() const pure @safe nothrow 
    {
        return findLastNodeByType(Node.Type.versionBlock).first;
    }

    @property string property() const pure @safe nothrow
    {
        return findLastNodeByType(Node.Type.property).first;
    }

    @property const(ValueToken) value() const pure @safe nothrow
    {
        return _value;
    }

    @property string file() const pure @safe nothrow
	{
        return _file;
	}

   /**
    * The line the current event is on: where the first token of what it reports
    * stands, or the closing bracket for the events that end something.
    *
    * Not how far the text has been read, which is usually further: telling a
    * value from an object, or finding the end of an expression, takes a look at
    * the token after it.
    */
    @property uint line() const pure @safe nothrow
	{
        return _eventLine;
	}

private:
    static if (is(T : const(char)[]))
        alias Char = char;
    else
        alias Char = Unqual!(ElementType!T);

   /*
    * Drops the innermost node.
    *
    * Written out rather than as `_stack.popBack()` because std.range's popBack
    * leaves the array in a state CTFE will not append to afterwards: the next
    * `_stack ~= node` fails with "cannot interpret at compile time", while the
    * same slicing done here appends fine.  Every juice file parsed at compile
    * time hits this the moment a second property follows the first.
    */
    void popNode()
    {
        _stack = _stack[0 .. $ - 1];
    }

   /*
    * The innermost node, by reference.
    *
    * Also not std.range's back(): that one takes the array by value, so CTFE
    * hands it a copy and a write through the returned ref lands in the copy and
    * is lost -- silently, with no error and a correct answer at run time.  That
    * is what made a dictionary parse as an array at compile time, since marking
    * the node as a dictionary never took effect.
    */
    ref Node topNode() return
    {
        return _stack[$ - 1];
    }

    void doError(string msg)
    {
        throw new JUICEException(_file, _line, msg);
    }

    void expected(uint line, string e, string found = null)
    {
        string msg = "Expected " ~ e;
        if (found != null)
            msg ~= text(" but ", found, " found.");

        throw new JUICEException(_file, line, msg);
    }

    bool isWhite(dchar c)
    {
        import std.ascii : isWhite;
        return c == 0 || isWhite(c);
    }

    Char popChar()
    {
        if (_text.empty) doError("Unexpected end of data.");
        static if (is(T : const(char)[]))
        {
            Char c = _text[0];
            _text = _text[1..$];
        }
        else
        {
            Char c = _text.front;
            _text.popFront();
        }

        return c;
    }

   /*
    * Reads one character, and the only place that does: everything else either
    * looks ahead or comes here.
    *
    * That is what keeps the line count right.  A line ends when its newline is
    * read, not when somebody looks at it -- a brace is looked past the moment
    * it is read, and counting there puts the last token of every line on the
    * line below.
    */
    Char takeChar()
    {
        Char c;

        if (_nextCh.isNull)
            c = popChar();
        else
        {
            c = _nextCh.get;
            _nextCh.nullify();
        }

        if (c == '\n')
            _line++;

        return c;
    }

    Char peekChar()
    {
        if (_nextCh.isNull)
        {
            if (_text.empty) return '\0';
            _nextCh = popChar();
        }
        return _nextCh.get;
    }

    Nullable!Char peekCharNullable()
    {
        if (_nextCh.isNull && !_text.empty)
        {
            _nextCh = popChar();
        }
        return _nextCh;
    }

    void skipWhitespace()
    {
        while (true)
        {
            auto c = peekCharNullable();

            if (c == '/' && !_text.empty())
            {
                static if (is(T : const(char)[]))
                {
                    Char next = _text[0];
                }
                else
                {
                    Char next = _text.front;
                }

                if (next == '/')
                {
                    while (!c.isNull && c != '\n')
                    {
                        takeChar();
                        c = peekCharNullable();
                    }
                }
                else if (next == '*')
                {
                    Char prev = 0;
                    int commentStart = _line;

                    takeChar();
                    c = peekCharNullable();

                    while (!c.isNull && (prev != '*' || c.get() != '/'))
                    {
                        if (prev == 0)
                            prev = '/';
                        else
                            prev = c.get();

                        takeChar();
                        c = peekCharNullable();
                    }

                    if (!c.isNull)
                    {
                        takeChar();
                        c = peekCharNullable();
                    } 
                    else
                        throw new JUICEException(_file, commentStart, "unterminated /* */ comment");
                }
            }

            if (c.isNull ||
                !isWhite(c.get))
            {
                return;
            }
            takeChar();
        }
    }

    Char getChar(bool SkipWhitespace = false)()
    {
        static if (SkipWhitespace) skipWhitespace();

        _curCh = takeChar();

        return _curCh.get;
    }

    Char curCh()
    {
        if (_curCh.isNull)
            return getChar();

        return _curCh.get;
    }

    void checkChar(bool SkipWhitespace = true)(char c, bool caseSensitive = true)
    {
        static if (SkipWhitespace) skipWhitespace();
        auto c2 = getChar();
        if (!caseSensitive) c2 = toLower(c2);

        if (c2 != c) 
            throw new JUICEException(_file, _line, text("Expected `", c, "`."));
    }

    bool testChar(bool SkipWhitespace = true, bool CaseSensitive = true)(char c)
    {
        static if (SkipWhitespace) skipWhitespace();
        auto c2 = peekChar();
        static if (!CaseSensitive) c2 = toLower(c2);

        if (c2 != c) return false;

        getChar();
        return true;
    }

    Token getToken()
    {
        // The line of the token, so not before the space ahead of it is gone.
        skipWhitespace();
        uint line = _line;
        auto ch = getChar();
        auto next = peekChar();

        // Skip comments
        if (ch == '/')
        {
            if (next == '/')
            {
                while (ch != '\n')
                {
                    ch = getChar();
                    next = peekChar();
                    if (next == '\0')
                        break;
                }

                skipWhitespace();
                if (peekChar() == '\0')
                    return Token(Token.Type.eof, _line);

                ch = getChar();
                next = peekChar();
                line = _line;
            }
            else if (next == '*')
            {
                getChar();
                while (ch != '*' || next != '/')
                {
                    ch = getChar();
                    next = peekChar();
                    if (next == '\0')
                        throw new JUICEException(_file, line, "unterminated /* */ comment");
                }

                getChar();
                skipWhitespace();
                if (peekChar() == '\0')
                    return Token(Token.Type.eof, _line);

                ch = getChar();
                next = peekChar();
                line = _line;
            }
        }

        // String
        if (ch == '"' || ch == '`' || ch == '\'' ||
            ((ch == 'r' || ch == 'q') && next == '"'))
        {
            return Token(doString());
        }

        // Number
        else if (isDigit(ch) || ch == '.')
        {
            return Token(doNumber());
        }

        // Identifier
        else if (isAlpha(ch) || ch == '_')
        {
            string id = doIdentifier();

            switch (id)
            {
                case "version":
                    return Token(Token.Type.ver, line);

                case "true":
                    return Token(ValueToken(_file, line, ValueToken.Type._true));

                case "false":
                    return Token(ValueToken(_file, line, ValueToken.Type._false));

                case "null":
                    return Token(ValueToken(_file, line, ValueToken.Type._null));

                default:
                    return Token(id, line);
            }
        }

        // Operator
        else
        {
            Operator op;

            switch (ch)
            {
                case ':':
                    return Token(Token.Type.colon, line);

                case ',':
                    return Token(Token.Type.comma, line);

                case '{':
                    return Token(Token.Type.leftBrace, line);

                case '}':
                    return Token(Token.Type.rightBrace, line);

                case '[':
                    return Token(Token.Type.leftSquareBracket, line);

                case ']':
                    return Token(Token.Type.rightSquareBracket, line);

                case '(':
                    return Token(Token.Type.leftBracket, line);

                case ')':
                    return Token(Token.Type.rightBracket, line);

                case '@':
                    if (next == '@')
                    {
                        getChar();
                        return Token(Token.Type.doubleBinding, line);
                    }
                    return Token(Token.Type.binding, line);

                default:
                    op = doOperator();
                    if (op == Operator.objectName)
                        return Token(Token.Type.objectName, line);
                    
                    return Token(op, line);
            }
        }

        return Token();
    }

    ValueToken doString()
    {
        dchar characterLiteral;
        string stringLiteral, raw;

        dchar doEscapeSequence()
        {
            string escape = "\\";
            dchar ch;
            ubyte i, sz;

            int hexDigitToNum(Char digit)
            {
                if (digit >= '0' && digit <= '9') 
                    return digit - '0';

                return toLower(digit) - 'a' + 10;
            }

            escape ~= getChar();
            switch (curCh)
            {
                case '\'':
                case '\"':
                case '\\':
                case '\?':
                    ch = curCh;
                    break;

                case '0':
                    ch = '\0';
                    break;
                case 'a':
                    ch = '\a';
                    break;
                case 'b':
                    ch = '\b';
                    break;
                case 'f':
                    ch = '\f';
                    break;
                case 'n':
                    ch = '\n';
                    break;
                case 'r':
                    ch = '\r';
                    break;
                case 't':
                    ch = '\t';
                    break;
                case 'v':
                    ch = '\v';
                    break;

                case '1': .. case '7':
                    uint val = (curCh - '0');
                    if (peekChar() >= '0' && peekChar() <= '7')
                    {
                        escape ~= getChar();
                        val = val * 8 + (curCh - '0');
                        if (peekChar() >= '0' && peekChar() <= '7')
                        {
                            escape ~= getChar();
                            val = val * 8 + (curCh - '0'); 
                        }
                    }
                    ch = val;
                    break;

                case 'x':
                    sz = 2;
                    goto case;
                case 'u':
                    if (sz == 0) 
                        sz = 4;
                    goto case;
                case 'U': 
                    if (sz == 0) 
                        sz = 8;
                    if ( isHexDigit(peekChar()) )
                    {
                        uint val = 0;

                        for (i = 1; i <= sz; i++)
                        {
                            escape ~= getChar();
                            val = val * 16 + hexDigitToNum(curCh);
                            if ( !isHexDigit(peekChar()) && i < sz)
                                doError(text("Escape hex sequence has ", i, " hex digits instead of ", sz));
                        }
                        ch = val;
                    }
                    else
                        doError(text("Undefined escape hex sequence ", escape, peekChar()));
                    break;

                case '&':
                    if (isAlpha(peekChar()) || peekChar() == '_') 
                    {
                        string entity = doIdentifier();

                        escape ~= entity;
                        if (testChar!(false)(';'))
                        {
                            escape ~= ';';
                            if (entity in NamedCharacterEntities)
                                ch = NamedCharacterEntities[entity];
                            else
                                doError(text("Unnamed character entity ", escape));
                        }
                        else
                            doError(text("Unterminated named entity ", escape));
                    }
                    break;

                default:
                    doError(text("Undefined escape sequence \\", curCh)); 
                    break;
            }

            raw ~= escape;
            stringLiteral ~= ch;
            return ch;
        }

        raw ~= curCh;

        switch (curCh) 
        {
            case '"':
                getChar();

                while (curCh != '"') 
                {
                    if (curCh == '\\')
                    {
                        doEscapeSequence();
                    }
                    else
                    {
                        stringLiteral ~= curCh;
                        raw ~= curCh;
                    }
                    getChar();
                }

                raw ~= curCh;
                break;

            case '`': 
                getChar();

                while (curCh != '`') 
                {
                    stringLiteral ~= curCh;
                    raw ~= curCh;
                    getChar();
                }

                raw ~= curCh;
                break;

            case 'r':
                raw ~= getChar();

                while (peekChar() != '"')
                {
                    raw ~= getChar();
                    stringLiteral ~= curCh;
                }

                raw ~= getChar();
                break;

            case 'q':
                break;

            case '\'':
                if (getChar() == '\\')
                {
                    characterLiteral = doEscapeSequence();
                }
                else
                {
                    raw ~= curCh;
                    characterLiteral = curCh;
                }

                checkChar!(false)('\'');
                raw ~= '\'';
                return ValueToken(_file, _line, raw, characterLiteral);

            default:
                doError("Not a string");
                break;
        }

        return ValueToken(_file, _line, raw, stringLiteral);
    }

    ValueToken doNumber()
    {
        enum State : ubyte
        {
            start = 0,
            integer,
            prefix,
            suffix,
            fraction,
            exponent,
            bin,
            hex,
            hexfract,
            end
        }

        enum { hex, dec }

        static immutable real[14] negtab =
        [ 1e-4096L,1e-2048L,1e-1024L,1e-512L,1e-256L,1e-128L,1e-64L,1e-32L,
          1e-16L,1e-8L,1e-4L,1e-2L,1e-1L,1.0L ];
        static immutable real[13] postab =
        [ 1e+4096L,1e+2048L,1e+1024L,1e+512L,1e+256L,1e+128L,1e+64L,1e+32L,
          1e+16L,1e+8L,1e+4L,1e+2L,1e+1L ];

        State state = State.start;
        char dot = 0;                        /* if decimal point has been seen */
        int exp = 0;
        ulong msdec = 0, lsdec = 0;
        ulong msscale = 1;
        bool isFloat = false;
        bool isHex = false;
        string raw;

        void parseNumber(alias Format)()
        {
            static if (Format == hex)
            {
                enum uint radix = 16;
                enum ulong msscaleMax = 0x1000_0000_0000_0000UL; // largest power of 16 a ulong holds
                enum ubyte expIter = 4; // iterate the base-2 exponent by 4 for every hex digit
                alias checkDigit = isHexDigit;
                /*
                * convert letter to binary representation: First clear bit
                * to convert lower space chars to upperspace, then -('A'-10)
                * converts letter A to 10, letter B to 11, ...
                */
                alias convertDigit = (int x) => isAlpha(x) ? ((x & ~0x20) - ('A' - 10)) : x - '0';
            }
            else static if (Format == dec)
            {
                enum uint radix = 10;
                enum ulong msscaleMax = 10_000_000_000_000_000_000UL; // largest power of 10 a ulong holds
                enum ubyte expIter = 1; // iterate the base-10 exponent once for every decimal digit
                alias checkDigit = isDigit;
                alias convertDigit = (int x) => x - '0';
            }
            else
                static assert(false, "Unrecognized number format used.");

            // Parse number
            while (checkDigit(peekChar()))
            {                        
                raw ~= getChar();

                if (msdec < (ulong.max - radix) / radix)
                {
                    msdec = msdec * radix + convertDigit(curCh);
                }
                else if (msscale < msscaleMax)
                {
                    lsdec = lsdec * radix + convertDigit(curCh);
                    msscale *= radix;
                }
                else
                {
                    exp += expIter;
                }

                exp -= dot;

                while (peekChar() == '_')
                    getChar();
            }
        }

        while (state != State.end) 
        {
            final switch (state)
            {
                case State.start:
                    if (curCh == '0')
                        state = State.prefix;
                    else if (curCh == '.')
                        state = State.fraction;
                    else if (isDigit(curCh))
                    {
                        state = State.integer;
                        msdec = msdec * 10 + (curCh - '0');
                    } 
                    else
                        doError(text("Unexpected symbol '", curCh, '\''));

                    raw ~= curCh;
                    break;

                case State.integer:
                    // Parse number
                    parseNumber!dec();

                    // Exponent
                    if (peekChar() == 'e')
                    {
                        raw ~= getChar();
                        isFloat = true;
                        state = State.exponent;
                    }
                    else if (peekChar() == '.')
                    {
                        raw ~= getChar();
                        state = State.fraction;
                    }
                    // Integer Suffix
                    else
                        state = State.suffix;
                    break;

                case State.prefix:
                    // Hex
                    if (peekChar() == 'x')
                    {
                        raw ~= getChar();
                        state = State.hex;
                        isHex = true;
                    }
                    // Bin
                    else if (peekChar() == 'b')
                    {
                        raw ~= getChar();
                        state = State.bin;
                    }
                    // Float
                    else if (peekChar() == '.')
                    {
                        raw ~= getChar();
                        state = State.fraction;
                    }
                    // Nil
                    else
                        return ValueToken(_file, _line, "0", 0);
                    break;

                case State.suffix:
                    // Parse integer suffix
                    if (peekChar() == 'u' || peekChar() == 'U') 
                    {
                        raw ~= getChar();
                        if (peekChar() == 'L')
                            raw ~= getChar();
                    }
                    else if (peekChar() == 'L') 
                    {
                        raw ~= getChar();
                        if (peekChar() == 'u' || peekChar() == 'U')
                            raw ~= getChar();
                    }  

                    state = State.end;
                    break;

                case State.fraction:
                    isFloat = true;
                    ++dot;

                    if (!isDigit(peekChar()))
                    {
                        if (isAlpha(peekChar()) || peekChar() == '_')
                            doError("no property `" ~ doIdentifier() ~ "` for type `int`");

                        state = State.end;
                    }

                    // Parse number
                    parseNumber!dec();

                    state = State.end;

                    // Float suffix
                    if (peekChar() == 'L' || 
                        peekChar() == 'F' || 
                        peekChar() == 'f')
                    {
                        raw ~= getChar();
                    }
                    // Exponent
                    else if (peekChar() == 'e')
                    {
                        raw ~= getChar();
                        state = State.exponent;
                    }
                    break;

                case State.exponent: 
                    {
                        int e = 0;
                        bool neg = false;

                        if (peekChar() == '+')
                        {
                            raw ~= getChar();
                        }
                        else if (peekChar() == '-')
                        {
                            raw ~= getChar();
                            neg = true;
                        }

                        if (!isDigit(peekChar()))
                            doError("missing exponent");

                        while (isDigit(peekChar()))
                        {                        
                            raw ~= getChar();

                            if (e < 0x7FFFFFFF / 10 - 10)
                                e = e * 10 + (curCh - '0');
                        }

                        exp += neg ? -e : e;

                        state = State.end;
                    }   break;

                case State.hex:
                    if (!isHexDigit(peekChar()))
                        doError("`0x` isn't a valid integer literal, use `0x0` instead");

                    parseNumber!hex();

                    if (peekChar() == 'p')
                    {
                        raw ~= getChar();
                        isFloat = true;
                        state = State.exponent;
                    }
                    else if (peekChar() == '.')
                    {
                        raw ~= getChar();
                        isFloat = true;
                        dot += 4;
                        state = State.hexfract;
                    }
                    else
                        state = State.suffix;
                    break;

                case State.hexfract:
                    if (!isHexDigit(peekChar()))
                    {
                        if (isAlpha(peekChar()) || peekChar() == '_')
                            doError("no property `" ~ doIdentifier() ~ "` for type `int`");

                        doError("fractional part expected, not `" ~ peekChar() ~ "`");
                    }

                    parseNumber!hex();

                    if (peekChar() == 'p' || peekChar() == 'P')
                    {
                        raw ~= getChar();
                        state = State.exponent;
                    }
                    else
                        doError("exponent required for hex float");
                    break;

                case State.bin:
                    if (peekChar() != '0' && peekChar() != '1')
                    {
                        if (isDigit(peekChar()))
                            doError("binary digit expected, not `" ~ peekChar() ~ "`");

                        doError("`0b` isn't a valid integer literal, use `0b0` instead");
                    }

                    while (peekChar() == '0' || peekChar() == '1')
                    {
                        raw ~= getChar();

                        msdec = msdec * 2 + (curCh - '0');

                        while (peekChar() == '_')
                            getChar();
                    }

                    state = State.suffix;
                    break;

                case State.end:
                    break;                    
            }
        }

        if (isFloat)
        {
            real test = 12.45;
            real ldval = msdec;
            if (msscale != 1)               /* if stuff was accumulated in lsdec */
                ldval = ldval * msscale + lsdec;

            if (isHex)
            {
                import std.math : ldexp;

                // Exponent is power of 2, not power of 10
                ldval = ldexp(ldval, exp);
            }
            else if (ldval)
            {
                uint u = 0;
                int pow = 4096;

                while (exp > 0)
                {
                    while (exp >= pow)
                    {
                        ldval *= postab[u];
                        exp -= pow;
                    }
                    pow >>= 1;
                    u++;
                }

                while (exp < 0)
                {
                    while (exp <= -pow)
                    {
                        ldval *= negtab[u];

                        if (ldval == 0) 
                            doError("range error");

                        exp += pow;
                    }

                    pow >>= 1;
                    u++;
                }
            }

            if (ldval == real.infinity)
                doError("number is too long");

            return ValueToken(_file, _line, raw, ldval);
        }

        return ValueToken(_file, _line, raw, msdec);
    }

    string doIdentifier()
    {
        Char next = peekChar();
        string identifier;

        if (isAlpha(curCh) || curCh == '_')
            identifier ~= curCh;

        while (isAlphaNum(next) || 
               next == '_' ||
               next == '.') 
        {
            identifier ~= getChar();
            next = peekChar();
        }

        return identifier;
    }

    Operator doOperator()
    {
        skipWhitespace();

        switch (curCh)
        {
            case '=':
                if (peekChar() == '>')
                {
                    getChar();
                    return Operator.objectName;
                }
                else if (peekChar() == '=')
                {
                    getChar();
                    return Operator.equal;
                }
                else
                {
                    auto ch = getChar();
                    string op = "=";

                    if (!isAlphaNum(ch) && 
                        ch != '{' &&
                        ch != '[' &&
                        ch != '(' &&
                        ch != '"' &&
                        ch != '\'' &&
                        ch != '_')
                    {
                        op ~= ch;
                    }

                    doError("Unknown operator `" ~ op ~ "`. Did you mean `==` instead?");
                }
                break;

            case '?':
                return Operator.ternaryIf;

            case '|':
                if (peekChar == '|')
                {
                    getChar();
                    return Operator.or;
                }
                return Operator.bitwiseOr;

            case '&':
                if (peekChar == '&')
                {
                    getChar();
                    return Operator.and;
                }
                return Operator.bitwiseAnd;

            case '^':
                return Operator.xor;

            case '!':
                if (peekChar() == '=')
                {
                    getChar();
                    return Operator.notEqual;
                }
                else if (peekChar() == '<')
                {
                    getChar();
                    if (peekChar() == '>')
                    {
                        getChar();
                        if (peekChar() == '=')
                        {
                            getChar();
                            return Operator.unordered;
                        }
                    
                        return Operator.unorderedOrEqual;
                    }
                    else if (peekChar() == '=')
                    {
                        getChar();
                        return Operator.unorderedOrGreater;
                    }
                    
                    return Operator.unorderedGreaterOrEqual;
                }
                else if (peekChar() == '>')
                {
                    getChar();
                    if (peekChar() == '=')
                    {
                        getChar();
                        return Operator.unorderedOrLess;
                    }
                    
                    return Operator.unorderedLessOrEqual;
                }
                return Operator.not;

            case '<':
                if (peekChar() == '=')
                {
                    getChar();
                    return Operator.lessOrEqual;
                }
                else if (peekChar() == '>')
                {
                    getChar();
                    if (peekChar() == '=')
                    {
                        getChar();
                        return Operator.lessGreaterOrEqual;
                    }

                    return Operator.lessOrGreater;
                }
                else if (peekChar() == '<')
                {
                    getChar();
                    return Operator.leftShift;
                }

                return Operator.less;

            case '>':
                if (peekChar() == '=')
                {
                    getChar();
                    return Operator.greaterOrEqual;
                }
                else if (peekChar() == '>')
                {
                    getChar();
                    if (peekChar() == '>')
                    {
                        getChar();
                        return Operator.unsignedRightShift;
                    }

                    return Operator.rightShift;
                }

                return Operator.greater;

            case '+':
                return Operator.add;

            case '-':
                return Operator.sub;

            case '~':
                return Operator.concat;

            case '*':
                return Operator.mul;

            case '/':
                return Operator.div;

            case '%':
                return Operator.mod;

            default:
                return Operator.nop;
        }

        return Operator.nop;
    }

    Token nextToken()
    {
        if (!_nextToken.isNull)
        {
            _curToken = _nextToken.get;
            // Not nullify(): it goes through destroy(), which initialises the
            // payload with emplaceInitializer, which for a zero-init type is a
            // memset -- and memset has no source, so CTFE cannot run it.  Token
            // is zero-init, so every juice file parsed at compile time would
            // stop here.  (Nullable!Char survives only because char.init is
            // 0xFF, which sends emplaceInitializer down its assignment branch.)
            _nextToken = Nullable!Token.init;
        }
        else
            _curToken = getToken();

        return _curToken;
    }

    Token peekToken()
    {
        if (_nextToken.isNull)
        {
            skipWhitespace();
            if (_text.empty && _nextCh.isNull)
                return Token(Token.Type.eof, _line);

            _nextToken = getToken();
        }

        return _nextToken.get;
    }

    Token checkToken(Token.Type type, string e = null)
    {
        auto token = nextToken();

        if (token.type != type)
            expected(token.line, e == null ? Token.typeToString(type) : e, token.str);

        return token;
    }

    bool testToken(Token.Type type)
    {
        if (peekToken().type == type)
        {
            nextToken();
            return true;
        }

        return false;
    }

    void doModule()
    {
        _eventLine = peekToken().line;

        if (peekToken().type == Token.Type.identifier)
        {
            Token cur = nextToken();

            if (testToken(Token.Type.objectName))
            {
                doObject(cur.data.identifier, checkToken(Token.Type.identifier, "object name").data.identifier);
            }
            else if (peekToken().type == Token.Type.colon)
            {
                _stack ~= Node(Node.Type.object);
                _evt = ParserEvent.startObject;
            }
            else if (peekToken().type == Token.Type.leftBrace)
            {
                doObject(cur.data.identifier);
            }
            else
                expected(peekToken().line, "`{`", peekToken().str);
        }
        else if (peekToken().type == Token.Type.ver)
        {
            _stack ~= Node(Node.Type.object);
            _evt = ParserEvent.startObject;
        }
        else if (peekToken().type == Token.Type.leftBrace)
            doObject();
        else
            expected(peekToken().line, "`{`", peekToken().str);
    }

    void doObject(string objectType = null, string objectName = null)
    {
        checkToken(Token.Type.leftBrace);

        _evt = ParserEvent.startObject;
        _stack ~= Node(Node.Type.object, objectName, objectType);
        _leftBraceCount++;
    }

   /*
    * One member of an object: a property, an element that names no property, or
    * a block for one version.
    *
    * Which of the first two it is takes one token after the name, and never a
    * look at what the name means: a colon makes it a property, a brace or `=>`
    * makes it the class of an element.  A dot settles nothing, since both an
    * attached property and a class spelled with its module have one.
    */
    void doMember()
    {
        auto cur = nextToken();
        _eventLine = cur.line;

        if (cur.type == Token.Type.ver)
        {
            checkToken(Token.Type.leftBracket);
            cur = checkToken(Token.Type.identifier);
            checkToken(Token.Type.rightBracket);
            checkToken(Token.Type.leftBrace);

            _evt = ParserEvent.startVersionBlock;
            _stack ~= Node(Node.Type.versionBlock, cur.data.identifier);
            _leftBraceCount++;
        }
        else if (cur.type == Token.Type.identifier)
        {
            if (testToken(Token.Type.objectName))
            {
                doObject(cur.data.identifier, checkToken(Token.Type.identifier, "object name").data.identifier);
            }
            else if (peekToken().type == Token.Type.leftBrace)
            {
                doObject(cur.data.identifier);
            }
            else
            {
                checkToken(Token.Type.colon, "`:` or `{`");
                _evt = ParserEvent.property;
                _stack ~= Node(Node.Type.property, cur.data.identifier);
            }
        }
        else if (cur.type == Token.Type.leftBrace)
        {
            // An object may leave its class out where a property or an array
            // says what it is.  Here nothing does: the default property of
            // what it stands in is as good as always declared with a base
            // class, and an object of that is not what anybody meant.
            throw new JUICEException(_file, cur.line,
                "an object needs its class here, or the property it is for: `Class {` or `property: {`");
        }
        else
            expected(cur.line, "property name", cur.str);
    }

    void doPropertyValue()
    {
        _eventLine = peekToken().line;

        if (peekToken().type == Token.Type.leftBrace)
        {
            doObject();
        }
        else if (testToken(Token.Type.binding))
        {
            _evt = ParserEvent.value;

            if (testToken(Token.Type.leftBrace))
            {
                _value = ValueToken(_file, _line, ValueToken.Type.expressionBinding, "");
                _exprText = "";
                _exprNames = null;
                doExpression();
                _value.text = _exprText;
                _value.names = _exprNames;
                checkToken(Token.Type.rightBrace);
            }
            else if (peekToken().type == Token.Type.identifier)
                _value = ValueToken(_file, _line, ValueToken.Type.binding, nextToken().data.identifier);
            else
                expected(_line, "property name", peekToken().str);
        }
        else if (testToken(Token.Type.doubleBinding))
        {
            _evt = ParserEvent.value;
            if (peekToken().type == Token.Type.identifier)
                _value = ValueToken(_file, _line, ValueToken.Type.doubleBinding, nextToken().data.identifier);
            else
                expected(_line, "property name", peekToken().str);
        }
        else
            doValue();
    }

    void doValue()
    {
        _eventLine = peekToken().line;

        if (peekToken().type == Token.Type.identifier)
        {
            auto t = nextToken();
            if (testToken(Token.Type.objectName))
            {
                doObject(t.data.identifier, checkToken(Token.Type.identifier, "object name").data.identifier);
            }
            else if (peekToken().type == Token.Type.leftBrace)
            {
                doObject(t.data.identifier);
            }
            else
            {
                _evt = ParserEvent.value;
                doPlainExpression();
            }
        }
        else if (peekToken().type == Token.Type.leftBrace)
        {
            doObject();
        }
        else if (testToken(Token.Type.leftSquareBracket))
        {
            _evt = ParserEvent.startArray;
            _stack ~= Node(Node.Type.array);
        }
        else
        {
            _evt = ParserEvent.value;
            doPlainExpression();
        }
    }

    /// An expression that is not a binding.
    void doPlainExpression()
    {
        _exprText = "";
        _exprNames = null;
        doExpression();

        switch (_value.type)
        {
            case ValueToken.Type.expression:
                _value.names = _exprNames;
                goto case;

            // A sign in front of a number has become a part of it by now.
            case ValueToken.Type.integerLiteral:
            case ValueToken.Type.floatLiteral:
                _value.text = _exprText;
                break;

            default:
                break;
        }
    }

    void doExpression()
    {
        doOrOr();

        if (peekToken().type == Token.Type.operator &&
            peekToken().data.operator == Operator.ternaryIf)
        {
            nextToken();
            pushValue(ValueToken(_file, _line, Operator.ternaryIf));
            _exprText ~= " ? ";
            doExpression();
            checkToken(Token.Type.colon);
            _exprText ~= " : ";
            pushValue(ValueToken(_file, _line, Operator.ternaryElse));
            doExpression();
        }
    }

    void doOrOr()
    {
        doAndAnd();

        while (peekToken().type == Token.Type.operator)
        {
            if (peekToken().data.operator == Operator.or)
            {
                _exprText ~= " || ";
                nextToken();
                doAndAnd();
                pushValue(ValueToken(_file, _line, Operator.or));
            }
            else 
                break;
        }
    }

    void doAndAnd()
    {
        doOr();

        while (peekToken().type == Token.Type.operator)
        {
            if (peekToken().data.operator == Operator.and)
            {
                _exprText ~= " && ";
                nextToken();
                doOr();
                pushValue(ValueToken(_file, _line, Operator.and));
            }
            else 
                break;
        }
    }

    void doOr()
    {
        doXor();

        while (peekToken().type == Token.Type.operator)
        {
            if (peekToken().data.operator == Operator.bitwiseOr)
            {
                _exprText ~= " | ";
                nextToken();
                doXor();
                pushValue(ValueToken(_file, _line, Operator.bitwiseOr));
            }
            else 
                break;
        }
    }

    void doXor()
    {
        doAnd();

        while (peekToken().type == Token.Type.operator)
        {
            if (peekToken().data.operator == Operator.xor)
            {
                _exprText ~= " ^ ";
                nextToken();
                doAnd();
                pushValue(ValueToken(_file, _line, Operator.xor));
            }
            else 
                break;
        }
    }

    void doAnd()
    {
        doCmp();

        while (peekToken().type == Token.Type.operator)
        {
            if (peekToken().data.operator == Operator.bitwiseAnd)
            {
                _exprText ~= " & ";
                nextToken();
                doCmp();
                pushValue(ValueToken(_file, _line, Operator.bitwiseAnd));
            }
            else 
                break;
        }
    }

    void doCmp()
    {
        doShift();

        while (peekToken().type == Token.Type.operator)
        {
            auto op = peekToken().data.operator;

            if (op == Operator.equal ||
                op == Operator.notEqual ||
                op == Operator.less ||
                op == Operator.lessOrEqual ||
                op == Operator.greater ||
                op == Operator.greaterOrEqual ||
                op == Operator.unordered ||
                op == Operator.unorderedOrEqual ||
                op == Operator.lessOrGreater ||
                op == Operator.lessGreaterOrEqual ||
                op == Operator.unorderedLessOrEqual ||
                op == Operator.unorderedOrLess ||
                op == Operator.unorderedGreaterOrEqual ||
                op == Operator.unorderedOrGreater)
            {
                _exprText ~= text(' ', Operators[op], ' ');
                nextToken();
                doShift();
                pushValue(ValueToken(_file, _line, op));
            }
            else 
                break;
        }
    }

    void doShift()
    {
        doAddSub();

        while (peekToken().type == Token.Type.operator)
        {
            auto op = peekToken().data.operator;

            if (op == Operator.leftShift ||
                op == Operator.rightShift ||
                op == Operator.unsignedRightShift)
            {
                _exprText ~= text(' ', Operators[op], ' ');
                nextToken();
                doAddSub();
                pushValue(ValueToken(_file, _line, op));
            }
            else 
                break;
        }
    }

    void doAddSub()
    {
        doMulDiv();

        while (peekToken().type == Token.Type.operator)
        {
            auto op = peekToken().data.operator;

            if (op == Operator.add ||
                op == Operator.sub ||
                op == Operator.concat)
            {
                _exprText ~= text(' ', Operators[op], ' ');
                nextToken();
                doMulDiv();
                pushValue(ValueToken(_file, _line, op));
            }
            else 
                break;
        }
    }

    void doMulDiv()
    {
        doUnaryExpression();

        while (peekToken().type == Token.Type.operator)
        {
            auto op = peekToken().data.operator;

            if (op == Operator.mul ||
                op == Operator.div ||
                op == Operator.mod)
            {
                _exprText ~= text(' ', Operators[op], ' ');
                nextToken();
                doUnaryExpression();
                pushValue(ValueToken(_file, _line, op));
            }
            else
                break;
        }
    }

    void doUnaryExpression()
    {
        Operator unaryOp = Operator.nop;

        if (peekToken().type == Token.Type.operator)
        {
            auto op = peekToken().data.operator;

            if (op == Operator.add)
            {
                _exprText ~= "+";
                nextToken();
                unaryOp = Operator.unaryPlus;
            }
            else if (op == Operator.sub)
            {
                _exprText ~= "-";
                nextToken();
                unaryOp = Operator.unaryMinus;
            }
            else if (op == Operator.not)
            {
                _exprText ~= "!";
                nextToken();
                unaryOp = Operator.not;
            }                
        }

        doPrimaryExpression();

        if (unaryOp != Operator.nop)
            pushValue(ValueToken(_file, _line, unaryOp));
    }

    void doPrimaryExpression()
    {
        auto token = _curToken.type == Token.Type.identifier 
                   ? _curToken 
                   : nextToken();

        if (token.type == Token.Type.literal)
        {
            _exprText ~= token.data.literal.text;
            pushValue(token.data.literal);
        }
        else if (token.type == Token.Type.identifier)
        {
            _exprNames ~= ValueToken.Name(_exprText.length, token.data.identifier.length);
            _exprText ~= token.data.identifier;
            pushValue(ValueToken(_file, _line, ValueToken.Type.identifier, token.data.identifier));
        }
        else if (token.type == Token.Type.leftBracket)
        {
            _exprText ~= "(";
            doExpression();
            _exprText ~= ")";
            checkToken(Token.Type.rightBracket);
        }
        else
            expected(token.line, "value", token.str);
    }    

    void pushValue(ValueToken value)
    {
        if (_value.type == ValueToken.Type.undefined)
            _value = value;
        else if (_value.type == ValueToken.Type.expression ||
                 _value.type == ValueToken.Type.expressionBinding)
        {
            _value.addToExpr(value);
        }
        else
        {
            ValueToken expr = ValueToken(_value.file, _value.line, ValueToken.Type.expression, "");
            expr.addToExpr(_value);
            expr.addToExpr(value);

            if (expr.parts.length == 1)
                _value = expr.parts[0];
            else
                _value = expr;
        }
    }

    Node findLastNodeByType(Node.Type type) @safe const
    {
        foreach_reverse(node; _stack)
        {
            if (node.type == type)
                return node;
        }

        return Node();
    }

    struct Token
    {
        enum Type
        {
            eof,
            identifier,
            ver,
            colon,
            comma,
            leftBracket,
            rightBracket,
            leftSquareBracket,
            rightSquareBracket,
            leftBrace,
            rightBrace,
            binding,
            doubleBinding,
            objectName,
            operator,
            literal
        }

        union Store
        {
            string identifier;
            Operator operator;
            ValueToken literal;
        }

        @property string str() pure const nothrow
        {
            if (type == Type.identifier)
                return text('`', data.identifier, '`');
            else if (type == Type.operator)
                return text('`', Operators[data.operator], '`');
            else if (type == Type.literal)
            {
                if (data.literal.type == ValueToken.Type._true)
                    return "`true`";
                else if (data.literal.type == ValueToken.Type._false)
                    return "`false`";
                else if (data.literal.type == ValueToken.Type._null)
                    return "`null`";
            }

            return typeToString(type);
        }

        Store data;
        uint line;
        Type type;

        this(Type type, uint line)
        {
            this.type = type;
            this.line = line;
        }

        this(string id, uint line)
        {
            this(Type.identifier, line);
            this.data.identifier = id;
        }

        this(Operator op, uint line)
        {
            this(Type.operator, line);
            this.data.operator = op;
        }

        this(ValueToken literal)
        {
            this(Type.literal, literal.line);
            this.data.literal = literal;
        }

        static string typeToString(Type type) pure @safe nothrow
        {
            final switch (type)
            {
                case Type.eof:
                    return "end of file";
                case Type.identifier:
                    return "identifier";
                case Type.ver:
                    return "version";
                case Type.colon:
                    return "`:`";
                case Type.comma:
                    return "`,`";
                case Type.leftBracket:
                    return "`(`";
                case Type.rightBracket:
                    return "`)`";
                case Type.leftSquareBracket:
                    return "`[`";
                case Type.rightSquareBracket:
                    return "`]`";
                case Type.leftBrace:
                    return "`{`";
                case Type.rightBrace:
                    return "`}`";
                case Type.binding:
                    return "`@`";
                case Type.doubleBinding:
                    return "`@@`";
                case Type.objectName:
                    return "`=>`";
                case Type.operator:
                    return "operator";
                case Type.literal:
                    return "value";
            }
        }
    }

    struct Node
    {
        enum Type {
            none,
            object,
            versionBlock,
            property,
            array,
            dictionary
        }

        this(Type nodeType, string v1 = null, string v2 = null)
        {
            type = nodeType;
            first = v1;
            second = v2;
        }

        string first;
        string second;
        Type   type;
    }

    uint           _line;       // how far the text has been read
    uint           _eventLine;  // where the current event is; see line
    string         _file;
    T              _text;
    ParserEvent    _evt;
    Node[]         _stack;
    Nullable!Char  _nextCh;
    Nullable!Char  _curCh;
    Nullable!Token _nextToken;
    Token          _curToken;
    ValueToken     _value;
    string         _exprText;

    // Where the names are in it.
    ValueToken.Name[] _exprNames;

    int            _leftBraceCount;
}

Parser!T createParser(T)(T text, uint line = __LINE__, string file = __FILE__)
if (isInputRange!T && !isInfinite!T && isSomeChar!(ElementEncodingType!T))
{
    return Parser!T(text, line, file);
}

unittest
{
    auto p = createParser("");
    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.end);
    p = createParser("   \t\n");
    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.end);
}

unittest
{
    auto p = createParser("{} ");
    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName.empty);
    assert(p.objectType.empty);
    p.next();
    assert(p.event == ParserEvent.endObject);
    p.next();
    assert(p.event == ParserEvent.end);
}

unittest
{
    // A document is one object.  What follows it is refused rather than
    // dropped: usually it is the rest of an object that a stray brace closed
    // too early.
    static void read(string markup)
    {
        auto p = createParser(markup, 1, "t.juice");
        do p.next(); while (p.event != ParserEvent.end);
    }

    read("Box { a: 1 }");
    read("Box { a: 1 }\n\n// a comment is not a second object\n/* nor is this */\n");

    assert(collectExceptionMsg!JUICEException(read("Box {\n    a: 1 }\n}\n"))
           == "t.juice(3): Expected end of file but `}` found.");
    assert(collectExceptionMsg!JUICEException(read("Box {\n    a: 1 },\n    b: 2\n}"))
           == "t.juice(2): Expected end of file but `,` found.");
    assert(collectExceptionMsg!JUICEException(read("Box {}\nBox {}"))
           == "t.juice(2): Expected end of file but `Box` found.");
}

unittest
{
    // Every event stands on the line that what it reports begins on, wherever
    // the line breaks are.
    static struct Place { ParserEvent event; uint line; }

    static Place[] places(string markup)
    {
        Place[] found;
        auto p = createParser(markup, 1, "t.juice");

        for (p.next(); p.event != ParserEvent.end; p.next())
            found ~= Place(p.event, p.line);

        return found;
    }

    with (ParserEvent)
    {
        // A brace at the end of a line, and values there too.
        assert(places("Box {\n    a: Box {\n        b: 1\n    },\n    c: [\n        2,\n        {\n        }\n    ]\n}\n")
               == [Place(startObject, 1),
                   Place(property, 2), Place(startObject, 2),
                   Place(property, 3), Place(value, 3), Place(endObject, 4),
                   Place(property, 5), Place(startArray, 5),
                   Place(value, 6),
                   Place(startObject, 7), Place(endObject, 8), Place(endArray, 9),
                   Place(endObject, 10)]);

        // A brace on a line of its own: the object begins with its class.
        assert(places("Box\n{\n    a:\n        Box => box\n        {\n        }\n}")
               == [Place(startObject, 1),
                   Place(property, 3), Place(startObject, 4), Place(endObject, 6),
                   Place(endObject, 7)]);

        // The keys of a dictionary, and a block for one version.
        assert(places("{\n    a: [\n        1: 2,\n        3:\n            4\n    ],\n    version (X) {\n        b: 5\n    }\n}")
               == [Place(startObject, 1),
                   Place(property, 2), Place(startArray, 2),
                   Place(key, 3), Place(value, 3), Place(key, 4), Place(value, 5), Place(endArray, 6),
                   Place(startVersionBlock, 7),
                   Place(property, 8), Place(value, 8), Place(endVersionBlock, 9),
                   Place(endObject, 10)]);
    }

    // What the lexer and the parser refuse is reported the same way.
    static string refusal(string markup)
    {
        return collectExceptionMsg!JUICEException(places(markup));
    }

    assert(refusal("Box {\n    5\n}") == "t.juice(2): Expected property name but value found.");
    assert(refusal("Box {\n    a: 0x\n}")
           == "t.juice(2): `0x` isn't a valid integer literal, use `0x0` instead");
    assert(refusal("Box {\n    a: 1\n    b: 2\n}") == "t.juice(3): Expected `,` or `}` but `b` found.");
    assert(refusal("Box {\n    a: 1 ]\n}") == "t.juice(2): Expected `}` but `]` found.");
}

unittest
{
    // What a member is, told by the token after its name.
    static string[] read(string markup)
    {
        string[] found;
        auto p = createParser(markup, 1, "t.juice");

        for (p.next(); p.event != ParserEvent.end; p.next())
        {
            switch (p.event)
            {
                case ParserEvent.startObject:
                    found ~= p.objectType ~ (p.objectName.empty ? "" : " " ~ p.objectName) ~ " {";
                    break;
                case ParserEvent.property:   found ~= p.property ~ ":";  break;
                case ParserEvent.value:      found ~= p.value.text;      break;
                case ParserEvent.endObject:  found ~= "}";               break;
                case ParserEvent.startArray: found ~= "[";               break;
                case ParserEvent.endArray:   found ~= "]";               break;
                default:                     found ~= text(p.event);
            }
        }

        return found;
    }

    assert(read(`Box { Lid {}, ui.Lid { a: 1 }, Lid => lid {}, Grid.row: 2, b: 3 }`)
           == ["Box {", "Lid {", "}", "ui.Lid {", "a:", "1", "}", "Lid lid {", "}",
               "Grid.row:", "2", "b:", "3", "}"]);

    // Objects inside objects, down to where a property is one again.
    assert(read(`{ a: { Lid { Lid { b: Lid {} } } } }`)
           == [" {", "a:", " {", "Lid {", "Lid {", "b:", "Lid {", "}", "}", "}", "}", "}"]);

    // An array may be empty, inside another one too.
    assert(read(`Box { a: [], b: [ ], c: [[], [1]], Lid { d: [] } }`)
           == ["Box {", "a:", "[", "]", "b:", "[", "]",
               "c:", "[", "[", "]", "[", "1", "]", "]",
               "Lid {", "d:", "[", "]", "}", "}"]);

    // The comma after a closing brace is there or not, and means the same.
    const spelled = read(`Box { Lid {}, a: {}, Lid {}, version (X) { b: 1 }, Lid {}, c: 2, }`);
    assert(read(`Box { Lid {} a: {} Lid {} version (X) { b: 1 } Lid {} c: 2 }`) == spelled);

    static string refusal(string markup)
    {
        return collectExceptionMsg!JUICEException(read(markup));
    }

    // Anywhere else it has to be.
    foreach (value; ["1", "b", "@b.c", "@{ b + c }", "[1]"])
        assert(refusal("Box { a: " ~ value ~ " Lid {} }")
               == "t.juice(1): Expected `,` or `}` but `Lid` found.");

    foreach (value; ["1 2", "Lid {} 2", "1: 1 2", "1: Lid {} 2"])
        assert(refusal("Box { a: [" ~ value ~ "] }")
               == "t.juice(1): Expected `,` or `]` but value found.");

    assert(refusal(`Box { a: [,] }`) == "t.juice(1): Expected value but `,` found.");
    assert(refusal(`Box { a: [ }`) == "t.juice(1): Expected value but `}` found.");

    // An object without a class has nothing to take one from here.
    foreach (markup; [`Box { { a: 1 } }`, `Box { b: 1, { a: 1 } }`, `Box { Lid {} { a: 1 } }`])
        assert(refusal(markup) == "t.juice(1): an object needs its class here, or the property it is for:"
                                  ~ " `Class {` or `property: {`");

    assert(refusal(`Box { Lid }`) == "t.juice(1): Expected `:` or `{` but `}` found.");
    assert(refusal(`Box { Lid {}`) == "t.juice(1): Expected `,` or `}` but end of file found.");
}

unittest 
{
    auto p = createParser(`
        JUICE.Unittest => NumberTest {
            // Decimal Integer
            dec_int: 123,
            dec_int_postfix: 123u,
            dec_int_postfix2: 123uL,
            dec_int_postfix3: 123L,
            // Hex integer
            hex_int: 0xA4,
            hex_int_postfix: 0xA4u,
            hex_int_postfix2: 0xA4L,
            hex_int_postfix3: 0xA4BUL,
            // Binary integer
            bin_int: 0b101010,
            bin_int_postfix: 0b101010u,
            bin_int_postfix2: 0b101010L,
            bin_int_postfix3: 0b101010uL,
            // Decimal float
            dec_float: 12.45,
            dec_float2: .5,
            dec_float3: 115e2,
            dec_float4: 115e-2,
            dec_float_exp: 1.22e3,
            dec_float_exp2: 1.22e+3,
            dec_float_exp3: 1.22e-3,
            // Hex float
            hex_float: 0xAB.CDp1,
            hex_float2: 0xABp2,
            hex_float3: 0xABp-2,
            hex_float4: 0xABp+2,
            hex_float5: 0xA.Bp+3,
            hex_float6: 0xA.Bp-3
        }
    `);

    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "NumberTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "dec_int");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 123);
    assert(p.value.text == "123");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "dec_int_postfix");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 123);
    assert(p.value.text == "123u");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 123);
    assert(p.value.text == "123uL");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 123);
    assert(p.value.text == "123L");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0xA4);
    assert(p.value.text == "0xA4");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0xA4);
    assert(p.value.text == "0xA4u");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0xA4);
    assert(p.value.text == "0xA4L");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0xA4B);
    assert(p.value.text == "0xA4BUL");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0b101010);
    assert(p.value.text == "0b101010");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0b101010);
    assert(p.value.text == "0b101010u");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0b101010);
    assert(p.value.text == "0b101010L");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0b101010);
    assert(p.value.text == "0b101010uL");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 12.45);
    assert(p.value.text == "12.45");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == .5);
    assert(p.value.text == ".5");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 115e2);
    assert(p.value.text == "115e2");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 115e-2);
    assert(p.value.text == "115e-2");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "dec_float_exp");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!double() == 1.22e3);
    assert(p.value.text == "1.22e3");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "dec_float_exp2");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 1.22e+3);
    assert(p.value.text == "1.22e+3");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "dec_float_exp3");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    //assert(p.value.get!real() == 1.22e-3);
    assert(p.value.text == "1.22e-3");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "hex_float");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 0xAB.CDp1);
    assert(p.value.text == "0xAB.CDp1");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "hex_float2");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 0xABp2);
    assert(p.value.text == "0xABp2");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "hex_float3");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 0xABp-2);
    assert(p.value.text == "0xABp-2");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "hex_float4");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 0xABp+2);
    assert(p.value.text == "0xABp+2");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "hex_float5");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 0xA.Bp+3);
    assert(p.value.text == "0xA.Bp+3");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "hex_float6");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.floatLiteral);
    assert(p.value.get!real() == 0xA.Bp-3);
    assert(p.value.text == "0xA.Bp-3");
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "NumberTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.end);
}

unittest
{
    auto p = createParser(`
        JUICE.Unittest => StringTest {
            /*//** String literals /***/
            str: "This is a simple string \U0001F632",
            str1: "String with \"quotes\" \&amp;\t\&lt;symbols\&gt; \u00a9",
            wysiwyg_str: r"This is a \WYSIWYG\ string",
            alternate_wysiwyg_str:` ~ "`This is a \"WYSYWYG\" string`, " ~ `
            /*** Character literals ***/
            ch1: '\t',
            ch2: '*',
            ch3: ' '            
        }`
    );

    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "StringTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "str");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == "This is a simple string \U0001F632");
    assert(p.value.text == `"This is a simple string \U0001F632"`);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "str1");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == "String with \"quotes\" \&amp;\t\&lt;symbols\&gt; \u00A9");
    assert(p.value.text == `"String with \"quotes\" \&amp;\t\&lt;symbols\&gt; \u00a9"`);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "wysiwyg_str");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == r"This is a \WYSIWYG\ string");
    assert(p.value.text == `r"This is a \WYSIWYG\ string"`);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "alternate_wysiwyg_str");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == `This is a "WYSYWYG" string`);
    assert(p.value.text == "`This is a \"WYSYWYG\" string`");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!char() == '\t');
    assert(p.value.text == "'\\t'");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!char() == '*');
    assert(p.value.text == "'*'");
    p.next();
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!char() == ' ');
    assert(p.value.text == "' '");
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "StringTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.end);
}

unittest
{
    auto p = createParser(`
        JUICE.Unittest => GenericTest {
            property1: 0,
            version (unittest) {
                property2: 2,
                property3: 3,
            }
            property4: 4,
            version (Win32) {
                property2: 20,
                property3: 30,
            },
            property5: 5,
            prop_set: {
                size: 10,
                fall: 0,
                thru: 11
            },
            cls: JUICE.Unittest {
                text: "Text",
                tag: 11,
                subcls: JUICE.Unittest => Sub1 {
                    sub_p1: 10,
                    sub_p2: 20,
                }
            }
        }`
    );

    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "GenericTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "property1");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0);
    p.next();
    assert(p.event == ParserEvent.startVersionBlock);
    assert(p.versionStr == "unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "property2");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 2);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "property3");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 3);
    p.next();
    assert(p.event == ParserEvent.endVersionBlock);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "property4");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 4);
    p.next();
    assert(p.event == ParserEvent.startVersionBlock);
    assert(p.versionStr == "Win32");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "property2");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 20);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "property3");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 30);
    p.next();
    assert(p.event == ParserEvent.endVersionBlock);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "property5");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 5);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "prop_set");
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "");
    assert(p.objectType == "");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "size");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 10);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "fall");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 0);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "thru");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 11);
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "");
    assert(p.objectType == "");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "cls");
    assert(p.objectName == "GenericTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "text");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == "Text");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "tag");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 11);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "subcls");
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "Sub1");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "sub_p1");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 10);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "sub_p2");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 20);
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "Sub1");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "GenericTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.end);
}

unittest 
{
    auto p = createParser(`
        JUICE.Unittest => ArraysTest {
            simple: 1,
            numbers: [1, 2, 3, 4, 5],
            strings: ["Array", "of", "strings"],
            objects: [
                JUICE.Unittest => Content1 {
                    tag: 1
                },
                JUICE.Unittest => Content2 {
                    tag: 2
                },
                JUICE.Unittest => Content3 {
                    tag: 3
                }
            ],
            associative: [
                1: "value1",
                2: JUICE.Unittest {
                    value: 20
                },
                3: JUICE.Unittest => Value3 {
                }
            ],
            nestedArrays: [
                [ 1, 2, 3 ],
                [ 4, 5, 6 ],
                [ 7, 8, 9 ]
            ]
        }
    `);

    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "ArraysTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "simple");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 1);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "numbers");
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 1);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 2);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 3);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 4);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 5);
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "strings");
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == "Array");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == "of");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == "strings");
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "objects");
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "Content1");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "tag");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 1);
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "Content1");
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "Content2");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "tag");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 2);
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "Content2");
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "Content3");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "tag");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 3);
    p.next();
    assert(p.event == ParserEvent.endObject);
    assert(p.objectName == "Content3");
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "associative");
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.key);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 1);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.stringLiteral);
    assert(p.value.get!string() == "value1");
    p.next();
    assert(p.event == ParserEvent.key);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 2);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "value");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 20);
    p.next();
    assert(p.event == ParserEvent.endObject);
    p.next();
    assert(p.event == ParserEvent.key);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 3);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "Value3");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.endObject);
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "nestedArrays");
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 1);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 2);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 3);
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 4);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 5);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 6);
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.startArray);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 7);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 8);
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == 9);
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.endArray);
    p.next();
    assert(p.event == ParserEvent.endObject);
    p.next();
    assert(p.event == ParserEvent.end);
}

unittest 
{
    auto p = createParser(`
        JUICE.Unittest => ExpressionTest {
            unary: -93,
            boolval: true,
            simple: -a + b * c,
            brackets: (a+b)/(a - b),
            unaryBr: -(-c + a + -93) * b,
            logic: a > 0 && (b + 10 < 100 || c >= 5),
            logic2: a >> v == 15 || b & 0b00000001u
        }
    `);

    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "ExpressionTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "unary");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.integerLiteral);
    assert(p.value.get!int() == -93);
    assert(p.value.text == "-93");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "boolval");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type._true);
    assert(p.value.get!bool() == true);
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "simple");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.expression);
    assert(p.value.expression.length == 6);
    assert(p.value.expression[0].type == ValueToken.Type.identifier);
    assert(p.value.expression[0].get!string == "a");
    assert(p.value.expression[1].type == ValueToken.Type.operator);
    assert(p.value.expression[1].get!Operator == Operator.unaryMinus);
    assert(p.value.expression[2].type == ValueToken.Type.identifier);
    assert(p.value.expression[2].get!string == "b");
    assert(p.value.expression[3].type == ValueToken.Type.identifier);
    assert(p.value.expression[3].get!string == "c");
    assert(p.value.expression[4].type == ValueToken.Type.operator);
    assert(p.value.expression[4].get!Operator == Operator.mul);
    assert(p.value.expression[5].type == ValueToken.Type.operator);
    assert(p.value.expression[5].get!Operator == Operator.add);
    assert(p.value.text == "-a + b * c");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "brackets");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.expression);
    assert(p.value.expression.length == 7);
    assert(p.value.expression[0].type == ValueToken.Type.identifier);
    assert(p.value.expression[0].get!string == "a");
    assert(p.value.expression[1].type == ValueToken.Type.identifier);
    assert(p.value.expression[1].get!string == "b");
    assert(p.value.expression[2].type == ValueToken.Type.operator);
    assert(p.value.expression[2].get!Operator == Operator.add);
    assert(p.value.expression[3].type == ValueToken.Type.identifier);
    assert(p.value.expression[3].get!string == "a");
    assert(p.value.expression[4].type == ValueToken.Type.identifier);
    assert(p.value.expression[4].get!string == "b");
    assert(p.value.expression[5].type == ValueToken.Type.operator);
    assert(p.value.expression[5].get!Operator == Operator.sub);
    assert(p.value.expression[6].type == ValueToken.Type.operator);
    assert(p.value.expression[6].get!Operator == Operator.div);
    assert(p.value.text == "(a + b) / (a - b)");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "unaryBr");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.expression);
    assert(p.value.expression.length == 9);
    assert(p.value.expression[0].type == ValueToken.Type.identifier);
    assert(p.value.expression[0].get!string == "c");
    assert(p.value.expression[1].type == ValueToken.Type.operator);
    assert(p.value.expression[1].get!Operator == Operator.unaryMinus);
    assert(p.value.expression[2].type == ValueToken.Type.identifier);
    assert(p.value.expression[2].get!string == "a");
    assert(p.value.expression[3].type == ValueToken.Type.operator);
    assert(p.value.expression[3].get!Operator == Operator.add);
    assert(p.value.expression[4].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[4].get!int() == -93);
    assert(p.value.expression[5].type == ValueToken.Type.operator);
    assert(p.value.expression[5].get!Operator == Operator.add);
    assert(p.value.expression[6].type == ValueToken.Type.operator);
    assert(p.value.expression[6].get!Operator == Operator.unaryMinus);
    assert(p.value.expression[7].type == ValueToken.Type.identifier);
    assert(p.value.expression[7].get!string == "b");
    assert(p.value.expression[8].type == ValueToken.Type.operator);
    assert(p.value.expression[8].get!Operator == Operator.mul);
    assert(p.value.text == "-(-c + a + -93) * b");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "logic");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.expression);
    assert(p.value.expression.length == 13);
    assert(p.value.expression[0].type == ValueToken.Type.identifier);
    assert(p.value.expression[0].get!string() == "a");
    assert(p.value.expression[1].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[1].get!int() == 0);
    assert(p.value.expression[2].type == ValueToken.Type.operator);
    assert(p.value.expression[2].get!Operator == Operator.greater);
    assert(p.value.expression[3].type == ValueToken.Type.identifier);
    assert(p.value.expression[3].get!string() == "b");
    assert(p.value.expression[4].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[4].get!int() == 10);
    assert(p.value.expression[5].type == ValueToken.Type.operator);
    assert(p.value.expression[5].get!Operator == Operator.add);
    assert(p.value.expression[6].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[6].get!int() == 100);
    assert(p.value.expression[7].type == ValueToken.Type.operator);
    assert(p.value.expression[7].get!Operator == Operator.less);
    assert(p.value.expression[8].type == ValueToken.Type.identifier);
    assert(p.value.expression[8].get!string() == "c");
    assert(p.value.expression[9].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[9].get!int() == 5);
    assert(p.value.expression[10].type == ValueToken.Type.operator);
    assert(p.value.expression[10].get!Operator == Operator.greaterOrEqual);
    assert(p.value.expression[11].type == ValueToken.Type.operator);
    assert(p.value.expression[11].get!Operator == Operator.or);
    assert(p.value.expression[12].type == ValueToken.Type.operator);
    assert(p.value.expression[12].get!Operator == Operator.and);
    assert(p.value.text == "a > 0 && (b + 10 < 100 || c >= 5)");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "logic2");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.expression);
    assert(p.value.expression.length == 9);
    assert(p.value.expression[0].type == ValueToken.Type.identifier);
    assert(p.value.expression[0].get!string() == "a");
    assert(p.value.expression[1].type == ValueToken.Type.identifier);
    assert(p.value.expression[1].get!string() == "v");
    assert(p.value.expression[2].type == ValueToken.Type.operator);
    assert(p.value.expression[2].get!Operator == Operator.rightShift);
    assert(p.value.expression[3].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[3].get!int() == 15);
    assert(p.value.expression[4].type == ValueToken.Type.operator);
    assert(p.value.expression[4].get!Operator == Operator.equal);
    assert(p.value.expression[5].type == ValueToken.Type.identifier);
    assert(p.value.expression[5].get!string() == "b");
    assert(p.value.expression[6].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[6].get!int() == 1);
    assert(p.value.expression[7].type == ValueToken.Type.operator);
    assert(p.value.expression[7].get!Operator == Operator.bitwiseAnd);
    assert(p.value.expression[8].type == ValueToken.Type.operator);
    assert(p.value.expression[8].get!Operator == Operator.or);
    assert(p.value.text == "a >> v == 15 || b & 0b00000001u");
    p.next();
    assert(p.event == ParserEvent.endObject);
    p.next();
    assert(p.event == ParserEvent.end);
}

unittest 
{
    auto p = createParser(`
        JUICE.Unittest => BindingTest {
            simple: @Object.property,
            simple_expr: @{Obj.bind},
            expression: @{ Obj.tag > 0 ? Enum.Value1 : Enum.Value2 | 0b0100111 },
            double: @@Obj.prop2
        }
    `);

    assert(p.event == ParserEvent.ready);
    p.next();
    assert(p.event == ParserEvent.startObject);
    assert(p.objectName == "BindingTest");
    assert(p.objectType == "JUICE.Unittest");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "simple");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.binding);
    assert(p.value.text == "Object.property");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "simple_expr");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.expressionBinding);
    assert(p.value.expression.length == 1);
    assert(p.value.expression[0].type == ValueToken.Type.identifier);
    assert(p.value.expression[0].get!string() == "Obj.bind");
    assert(p.value.text == "Obj.bind");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "expression");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.expressionBinding);
    assert(p.value.expression.length == 9);
    assert(p.value.expression[0].type == ValueToken.Type.identifier);
    assert(p.value.expression[0].get!string() == "Obj.tag");
    assert(p.value.expression[1].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[1].get!int() == 0);
    assert(p.value.expression[2].type == ValueToken.Type.operator);
    assert(p.value.expression[2].get!Operator == Operator.greater);
    assert(p.value.expression[3].type == ValueToken.Type.operator);
    assert(p.value.expression[3].get!Operator == Operator.ternaryIf);
    assert(p.value.expression[4].type == ValueToken.Type.identifier);
    assert(p.value.expression[4].get!string() == "Enum.Value1");
    assert(p.value.expression[5].type == ValueToken.Type.operator);
    assert(p.value.expression[5].get!Operator == Operator.ternaryElse);
    assert(p.value.expression[6].type == ValueToken.Type.identifier);
    assert(p.value.expression[6].get!string() == "Enum.Value2");
    assert(p.value.expression[7].type == ValueToken.Type.integerLiteral);
    assert(p.value.expression[7].get!int() == 0b0100111);
    assert(p.value.expression[8].type == ValueToken.Type.operator);
    assert(p.value.expression[8].get!Operator == Operator.bitwiseOr);
    assert(p.value.text == "Obj.tag > 0 ? Enum.Value1 : Enum.Value2 | 0b0100111");
    p.next();
    assert(p.event == ParserEvent.property);
    assert(p.property == "double");
    p.next();
    assert(p.event == ParserEvent.value);
    assert(p.value.type == ValueToken.Type.doubleBinding);
    assert(p.value.get!string() == "Obj.prop2");
    p.next();
    assert(p.event == ParserEvent.endObject);
    p.next();
    assert(p.event == ParserEvent.end);
}
