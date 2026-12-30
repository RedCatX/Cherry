module cherry.core.juice.compiler;

import std.conv : text, to;

import cherry.core.juice.syntax;
import cherry.core.juice.parser;

/*
* A string as a D string literal: quoted, with everything that needs escaping
* escaped.
*
* What the translator needs it for is the one remove it cannot avoid: a value
* reaches juiceLiteral as a template argument that is itself a string, so the
* D expression for that value -- which for a string from the markup is already
* a quoted literal -- has to be spelled as the text of one.
*/
private string dStringLiteral(string value) pure
{
    static immutable hex = "0123456789abcdef";

    string result = `"`;

    foreach (ch; value)
    {
        switch (ch)
        {
            case '"':  result ~= `\"`;  break;
            case '\\': result ~= `\\`;  break;
            case '\n': result ~= `\n`;  break;
            case '\r': result ~= `\r`;  break;
            case '\t': result ~= `\t`;  break;

            default:
                // Bytes below space are the only ones a literal cannot carry;
                // everything else, multi-byte UTF-8 included, rides through.
                if (ch < 0x20)
                    result ~= `\x` ~ hex[ch >> 4] ~ hex[ch & 0xF];
                else
                    result ~= ch;
        }
    }

    return result ~ `"`;
}

unittest
{
    assert(dStringLiteral("Cherry") == `"Cherry"`);
    assert(dStringLiteral(`say "hi"`) == `"say \"hi\""`);
    assert(dStringLiteral("a\\b") == `"a\\b"`);
    assert(dStringLiteral("line\nbreak") == `"line\nbreak"`);
    assert(dStringLiteral("bell\x07") == `"bell\x07"`);
    assert(dStringLiteral("вишня") == "\"вишня\"", "UTF-8 rides through untouched");

    // What the translator actually asks of it: a lexeme that is already a
    // quoted literal, spelled as the text of one.
    assert(dStringLiteral(`"Cherry"`) == `"\"Cherry\""`);
    assert(dStringLiteral(`"say \"hi\""`) == `"\"say \\\"hi\\\"\""`);
}

struct JuiceCompiler
{
    import cherry.core.juice.parser;
    import std.array : empty, join;

    static string loadFromText(string text, string filename, uint startLine = 1)
    {
        try
        {
            auto compiler = JuiceCompiler(text, filename, startLine);
            compiler.run();
            return compiler._output.join("\n");
        }
        catch (JUICEException error)
        {
            // Said in the way everything else is that goes wrong with markup.
            return "static assert(false, " ~ dStringLiteral(error.msg) ~ ");";
        }
    }

    @disable this();

    this(string juiceText, string filename, uint startLine = 1)
    {
        _parser = createParser(juiceText, startLine, filename);
        assert(_parser.event == ParserEvent.ready, "Failed to parse " ~ filename); 
        _parser.next;
    }

    void run()
    {
        // Everything the generated code needs, brought in by the generated
        // code itself.  What lands in somebody else's constructor cannot
        // depend on what that module happened to import -- and the preamble is
        // three lines now because the rest of what it used to carry lives in
        // convert.d as ordinary, testable code.
        //
        // Braced, so the names invented below belong to this mixin alone: two
        // juice files loaded into one constructor would otherwise collide on
        // __obj1.
        _output ~= "{";
        _output ~= "import cherry.core.juice.convert;";
        _output ~= "import cherry.core.rtti : getRtti;";
        _output ~= "import cherry.core.binding;";
        _output ~= "import cherry.core.value : Value;";
        _output ~= "enum __fn = " ~ dStringLiteral(_parser.file) ~ ";";
        _output ~= "static assert(is(typeof(this)), juiceError(__fn, 1, " ~
                   dStringLiteral("juice must be compiled inside a class member; put "
                                  ~ "`mixin(LoadComponents!\"" ~ _parser.file
                                  ~ "\")` in a constructor") ~ "));";

        while (_parser.event != ParserEvent.end)
        {
            switch (_parser.event)
            {
                case ParserEvent.startObject:
                    if (_stack.empty)
                        startRoot();
                    else
                        startObject();
                    break;

                case ParserEvent.endObject:   endObject();   break;
                case ParserEvent.startArray:  startArray();  break;
                case ParserEvent.endArray:    endArray();    break;
                case ParserEvent.property:    startProperty(); break;
                case ParserEvent.value:       addValue();    break;

                case ParserEvent.key:
                    // TODO: check for associative array
                    // TODO: check key type (???)
                    break;

                default:
                    assert(false, "Not implemented yet");
            }

            _parser.next();
        }

        _output ~= "}";
    }

private:
    /// The object that is there already: the one whose code this becomes.
    void startRoot()
    {
        ++_objectCount;
        _stack ~= StackItem(Entity.object, "this", null, _parser.line);

        if (_parser.objectType.empty)
            return;

        verifyObjectType(_parser.objectType);
        _output ~= "static assert(is(typeof(this) : " ~ _parser.objectType ~ "), juiceError(__fn, " ~ 
                   text(_parser.line, ", ",
                        dStringLiteral("root object type mismatch - juice declares `" ~ _parser.objectType ~ 
                                       "`, but loads from `"), " ~ typeof(this).stringof ~ ", dStringLiteral("`"), "));");

        if (_parser.objectName.empty)
            return;

        _output ~= "static assert(is(typeof(" ~ _parser.objectName ~ ")), juiceNotDeclared(__fn, " ~ 
                   text(_parser.line, ", ", dStringLiteral(_parser.objectName), "));");
        _output ~= "static assert(is(typeof(" ~ _parser.objectName ~ ") : typeof(this)), juiceTypeMismatch(__fn, " ~ 
                   text(_parser.line, ", typeof(", _parser.objectName, ").stringof, typeof(this).stringof));");
        _output ~= lineAt(_parser.line);
        _output ~= _parser.objectName ~ " = this;";
    }

    void startObject()
    {
        ++_objectCount;

        string name = _parser.objectName;
        string type = _parser.objectType;

        // An element without a property.  Its class was told from a property by
        // the missing colon, so a colon that was forgotten looks the same; say so
        // when the name gives it away.
        if (_stack[$-1].entity == Entity.object)
            _output ~= "static assert(is(" ~ type ~ " == class) || !__traits(hasMember, typeof("
                     ~ _stack[$-1].name ~ "), " ~ dStringLiteral(type) ~ "), juiceMissingColon(__fn, "
                     ~ text(_parser.line, ", ", dStringLiteral(type), "));");

        if (type.empty)
        {
            name = text("__obj", _objectCount);

            assert(_stack.length >= 2);

            if (_stack[$-1].entity == Entity.property)
            {
                type = text("__T", _objectCount);
                _output ~= "alias " ~ type ~ " = typeof(" ~ _stack[$-2].name ~ "." ~ _stack[$-1].name ~ ");";
                verifyObjectType(type);
                _output ~= "static assert(__traits(compiles, new " ~ type ~ "), juiceNoDefaultConstructor(__fn, " ~
                           text(_parser.line, ", " ~ type ~ ".stringof));");
            }
            else
            {
                // startArray already worked the element type out and left it on
                // the stack item; there is nothing here to work out again.  The
                // object joins the elements when it closes, like one that names
                // its class.
                assert(_stack[$-1].entity == Entity.array);
                type = _stack[$-1].type;
            }

            _output ~= lineAt(_parser.line);
            _output ~= "auto " ~ name ~ " = new " ~ type ~ ";";
        }
        else
        {
            verifyObjectType(type);
            _output ~= "static assert(__traits(compiles, new " ~ type ~ "), juiceNoDefaultConstructor(__fn, " ~
                       text(_parser.line, ", ", dStringLiteral(type), "));");

            if (name.empty)
            {
                name = text("__obj", _objectCount);
                _output ~= "auto " ~ name ~ " = new " ~ type ~ ";";
            }
            else
            {
                verifyName(name, type);
                _output ~= lineAt(_parser.line);
                _output ~= name ~ " = new " ~ type ~ ";";
            }
        }

        _stack ~= StackItem(Entity.object, name, null, _parser.line);
    }

    void endObject()
    {
        auto object = _stack[$-1];
        _stack = _stack[0 .. $ - 1];

        if (object.content.length)
            assignContent(object);

        // Not for the root object, which is nobody's value.
        if (_stack.length)
            endValue(object.name, object.line);
    }

    void startProperty()
    {
        // Properties may be only inside object
        assert(!_stack.empty() && _stack[$-1].entity == Entity.object);

        string propertyName = _parser.property;

        // A dot makes it an attached property: everything before the last one is
        // the type that registered it, the rest is the name it registered.
        // Nothing else in the grammar puts a dot in a property name.
        size_t dot = propertyName.length;

        foreach (i; 0 .. propertyName.length)
            if (propertyName[i] == '.')
                dot = i;

        immutable attached = dot < propertyName.length;

        if (attached)
        {
            _stack ~= StackItem(Entity.property, 
                                propertyName[dot + 1 .. $],
                                null,
                                _parser.line,
                                false,
                                null,
                                propertyName[0 .. dot]);
        }
        else
        {
            string owner = _stack[$-1].name;

            _output ~= "static assert(__traits(hasMember, typeof(" ~ owner ~ "), " ~ dStringLiteral(propertyName) ~ "), juiceNoMember(__fn, " ~
                       text(_parser.line, ", typeof(", owner, ").stringof, ", dStringLiteral(propertyName), "));");
            _stack[$-1].given ~= propertyName;
            _stack ~= StackItem(Entity.property, propertyName, null, _parser.line);
        }
    }

    void startArray()
    {
        string elementType = text("__E", ++_arrayCount);
        string propName;

        _output ~= "alias " ~ elementType ~ " = " ~ elementTypeExpr(propName) ~ ";";
        _output ~= "static assert(!is(" ~ elementType ~ " == void), juiceNotContainer(__fn, " ~
                                  text(_parser.line, ", ", dStringLiteral(propName), "));");

        // Named here, by the number this array opened with.  By the time it
        // closes the count has moved on to whatever was nested inside it.
        _stack ~= StackItem(Entity.array, text("__arr", _arrayCount),
                            elementType, _parser.line, false);
    }

    void endArray()
    {
        assert(_stack.length >= 3); // minimal patch: object -> property -> array
        assert(_stack[$-1].entity == Entity.array);

        // Named, and declared with the element type the array was opened with,
        // rather than pasted into whatever comes next.
        //
        // The type is the point: `[b1, b2]` of a derived class infers an array
        // *of that class*, and D does not let one of those stand in for an array
        // of the base -- rightly, since writing a base into it would be unsound.
        // Declaring the element type converts each element on the way in, where
        // it is still safe.
        auto array = _stack[$-1];
        _stack = _stack[0 .. $ - 1];

        _output ~= array.type ~ "[] " ~ array.name ~ " = ["
                 ~ array.elements.join(",") ~ "];";

        endValue(array.name, array.line, true);
    }

   /*
    * An object or an array is finished, and goes to whatever it was written for:
    * the name it has in the generated code stands for it.
    */
    void endValue(string name, uint line, bool isArray = false)
    {
        final switch (_stack[$-1].entity)
        {
            // An element without a property: kept until the object it is in
            // closes, when all of them are known.
            case Entity.object:
                _stack[$-1].content ~= name;
                _stack[$-1].contentLines ~= line;
                break;

            case Entity.property:
                auto property = _stack[$-1];
                immutable object = _stack[$-2].name;
                immutable target = object ~ "." ~ property.name;

                _output ~= lineAt(property.line);

                if (!property.owner.empty)
                    _output ~= assignAttached(object, property.owner, property.name, name, property.line);
                else if (isArray)
                    _output ~= assignArray(target, name);
                else
                    _output ~= assignBuilt(target, name);

                _stack = _stack[0 .. $ - 1];
                break;

            case Entity.array:
                _stack[$-1].elements ~= name;
                break;

            // An item of an associative array.
            case Entity.key:
                _stack[$-1].elements ~= _stack[$-1].name ~ " : " ~ name;
                _stack = _stack[0 .. $ - 1];
                break;
        }
    }

    /// Something that was written out in one piece: a literal or a binding.
    void addValue()
    {
        assert(_stack.length >= 2); // minimal patch: object -> property -> value

        // An element of an array converts to the element type the array was
        // opened with, by the same channel a property value takes -- it is a
        // lexeme either way.
        if (_stack[$-1].entity == Entity.array)
        {
            if (_parser.value.names.length)
                _output ~= verifyNames(_parser.value, _parser.line);

            _stack[$-1].elements ~= valueAs(_stack[$-1].type, _parser.line);
            return;
        }

        if (_stack[$-1].entity != Entity.property)
            return;

        auto property = _stack[$-1];
        immutable object = _stack[$-2].name;

        if (isBinding(_parser.value.type))
            _output ~= assignBinding(object, property.owner, property.name, property.line);
        else
            assignValue(object, property.owner, property.name, property.line);

        // The property is done with -- endValue pops the ones it fills, and
        // without this the next property in the object finds one still open.
        _stack = _stack[0 .. $ - 1];
    }

    static bool isBinding(ValueToken.Type type)
    {
        return type == ValueToken.Type.binding
            || type == ValueToken.Type.doubleBinding
            || type == ValueToken.Type.expressionBinding;
    }

   /*
    * A value that is given once: a literal, or what a name stands for.
    *
    * The two take different ways.  A literal goes by its spelling, so that the
    * build can tell a wrong one; a name means something only here, where the code
    * lands, and is a value when the property gets it.
    */
    void assignValue(string obj, string owner, string prop, uint line)
    {
        const value = _parser.value;
        immutable isNamed = value.names.length != 0;

        if (isNamed)
            _output ~= verifyNames(value, line);

        _output ~= lineAt(line);

        if (owner.length)
            _output ~= assignAttached(obj, owner, prop, isNamed ? named(value, line) : value.text, line);
        else
            _output ~= obj ~ "." ~ prop ~ " = " ~ valueAs("typeof(" ~ obj ~ "." ~ prop ~ ")", line) ~ ";";
    }

    /// The value the parser is at, converted to a type.
    string valueAs(string type, uint line)
    {
        return _parser.value.names.length
            ? "juiceBound!(" ~ type ~ ")(" ~ named(_parser.value, line) ~ ")"
            : "juiceLiteral!(" ~ type ~ ", " ~ dStringLiteral(_parser.value.text) ~ ")";
    }

    /// What a value with names in it stands for.
    static string named(const ValueToken value, uint line)
    {
        return "juiceThere(" ~ value.text ~ ", __fn, "
             ~ text(line, ", ", dStringLiteral(value.text)) ~ ")";
    }

    /// Has every name in it checked.
    static string verifyNames(const ValueToken value, uint line)
    {
        string result;

        foreach (name; value.names)
        {
            immutable path = value.text[name.start .. name.start + name.length];

            result ~= "static assert(is(typeof(" ~ path ~ ")), juiceNoPath(__fn, "
                    ~ text(line, ", ", dStringLiteral(path)) ~ "));";
        }

        return result;
    }

    void verifyObjectType(string type)
    {
        _output ~= "static assert(is(" ~ type ~ " == class), juiceNotAClass(__fn, " ~ 
                                  text(_parser.line, ", ", dStringLiteral(type), "));");
        _output ~= "static assert(!__traits(isAbstractClass, " ~ type ~ "), juiceAbstractClass(__fn, " ~ 
                                  text(_parser.line, ", ", dStringLiteral(type), "));");
    }

    /// An object with a name goes to a variable of the class the code lands in.
    void verifyName(string name, string type)
    {
        _output ~= "static assert(is(typeof(" ~ name ~ ")), juiceNotDeclared(__fn, " ~ 
                   text(_parser.line, ", ", dStringLiteral(name), "));");
        _output ~= "static assert(is(typeof(" ~ name ~ ") : " ~ type ~ "), juiceTypeMismatch(__fn, " ~ 
                   text(_parser.line, ", typeof(", name, ").stringof, " ~ type ~ ".stringof));");
    }

    /// Has the D compiler take what follows for this line of the juice file.
    string lineAt(uint line)
    {
        return text("#line ", line, " ", dStringLiteral(_parser.file));
    }

   /*
    * The stack is shortened by re-slicing and never by popBack.
    *
    * `popBack` on a member array is not interpretable at compile time: append
    * to the same array afterwards and DMD gives up with "cannot interpret" on
    * the append, naming a line that has nothing wrong with it.  Two properties
    * in one object is enough to reach it.  Re-slicing does the same job and
    * CTFE follows it, which is what this whole compiler runs under.
    */
    enum Entity { object, property, array, key };
    struct StackItem
    {
        Entity entity;
        string name;
        string type; 
        uint line; // line of the start entity definition
        bool associative; // marker of associative array
        string[] elements; // for arrays
        string owner; // for attached properties
        string[] content;      // for objects: the elements without a property,
        uint[]   contentLines; // the line of each,
        string[] given;        // and the properties set by name
    }

    string elementTypeExpr(out string propertyName)
    {
        size_t i = _stack.length;
        uint depth = 0;

        while (i > 0 && (_stack[i - 1].entity == Entity.array ||
                         _stack[i - 1].entity == Entity.key))
        {
            if (_stack[i - 1].entity == Entity.array)
                ++depth;
            --i;
        }

        // What is left after the arrays is the property the outermost one is
        // the value of, and the object that property belongs to.
        assert(i >= 2 && _stack[i - 1].entity == Entity.property);

        propertyName = _stack[i - 1].name;

        string result = "typeof(" ~ _stack[i - 2].name ~ "." ~ _stack[i - 1].name ~ ")";

        // One unwrapping for the array being opened, plus one for each array
        // already between it and the property: `items` is a container, an
        // element of it is a container again when the markup nests.
        foreach (_; 0 .. depth + 1)
            result = "JuiceElementType!(" ~ result ~ ")";

        return result;
    }

   /*
    * A property put under a binding.
    *
    * What is emitted is a call to bindTo with three parts worked out here: the
    * target property object, an expression that reads the source, and for a
    * two-way binding an assignment to it.  The path never travels as a string to
    * be looked up -- it goes into the generated code as D, which is what makes a
    * misspelling a build error rather than a binding that quietly never fires.
    */
    string assignBinding(string obj, string owner, string prop, uint line)
    {
        const value = _parser.value;
        // No check for a two-way expression: the grammar takes `@@` only with
        // an identifier, so the parser has already refused one.
        immutable twoWay = value.type == ValueToken.Type.doubleBinding;

        string result = lineAt(line) ~ "\n";
        string target;

        // What makes a value for it out of what was read.  For an attached property
        // that shows at run time only.
        string convert = "juiceBoxed(__p, ";
        string place = ", __fn, " ~ text(line);

        if (owner.length)
            target = "juiceProperty(getRtti!(" ~ owner ~ ")(), " ~ dStringLiteral(prop)
                   ~ ", __fn, " ~ text(line) ~ ")";
        else
        {
            convert = "juiceBoxed!(typeof(" ~ obj ~ "." ~ prop ~ "))(";
            place = null;
            target = "typeof(" ~ obj ~ ")." ~ prop ~ "Property";
            result ~= "static assert(__traits(hasMember, typeof(" ~ obj ~ "), "
                   ~ dStringLiteral(prop ~ "Property") ~ "), juiceNotBindableTarget(__fn, "
                   ~ text(line, ", typeof(", obj, ").stringof, ", dStringLiteral(prop)) ~ "));\n";
        }

        // Which of the names are sources is settled where the types are.  An
        // enum member sits in an expression exactly like a path does, so it is
        // enough for one of them to be something to listen to.
        string anySource;

        foreach (name; value.names)
        {
            immutable path = value.text[name.start .. name.start + name.length];

            result ~= "static assert(is(typeof(" ~ path ~ ")), juiceNoPath(__fn, "
                    ~ text(line, ", ", dStringLiteral(path)) ~ "));\n";

            if (anySource.length)
                anySource ~= " || ";

            anySource ~= isSource(path);
        }

        result ~= "static assert(" ~ (anySource.length ? anySource : "false")
                ~ ", juiceNoBindingSource(__fn, "
                ~ text(line, ", ", dStringLiteral(value.text)) ~ "));\n";

        immutable source = value.text;
        immutable write = twoWay
            ? "(Value __v) { " ~ source ~ " = __v.get!(typeof(" ~ source ~ ")); }"
            : "null";

        return result
             ~ "{ auto __p = " ~ target ~ "; bindTo(" ~ obj ~ ", __p, "
             ~ (twoWay ? "BindingMode.twoWay" : "BindingMode.oneWay")
             ~ ", (ref Trail __trail) => " ~ convert ~ withPaths(value, path => readPath(path))
             ~ place ~ "), " ~ write ~ "); }";
    }

    /// The text of a binding with something else in place of every name in it.
    static string withPaths(const ValueToken value, string delegate(string path) replacement)
    {
        string result;
        size_t end;

        foreach (name; value.names)
        {
            result ~= value.text[end .. name.start];
            end = name.start + name.length;
            result ~= replacement(value.text[name.start .. end]);
        }

        return result ~ value.text[end .. $];
    }

    /// The names a path consists of.
    static string[] linksOf(string path)
    {
        string[] result;
        size_t start;

        foreach (i; 0 .. path.length)
        {
            if (path[i] == '.')
            {
                result ~= path[start .. i];
                start = i + 1;
            }
        }

        return result ~ path[start .. $];
    }

   /*
    * The D that reads a path and notes down each of its links as something to
    * listen to.
    *
    * `person.address.city` is read name by name, each from the object the one
    * before has given.  Where that begins depends on what the names mean: with
    * `person` in the usual case, and later where a module or a class comes first.
    * All the possibilities are written out as strings, and the one that fits is
    * mixed in.  If none does the path is a constant, and stays what it is.
    */
    static string readPath(string path)
    {
        immutable names = linksOf(path).idup;

        string result = "mixin(";
        string prefix;

        foreach (i, name; names)
        {
            prefix ~= (i ? "." : "") ~ name;

            string read = i == 0
                ? "followHead!" ~ dStringLiteral(name) ~ "(__trail, this, " ~ name ~ ")"
                : prefix;

            foreach (next; names[i + 1 .. $])
                read = "followLink!(" ~ dStringLiteral(next) ~ ", __o => __o." ~ next
                     ~ ")(__trail, " ~ read ~ ")";

            result ~= "is(typeof(" ~ prefix ~ ")) ? `" ~ read ~ "` : ";
        }

        return result ~ "`" ~ path ~ "`)";
    }

   /*
    * The condition for a path to be a source: its last link says when it
    * changes.  Where that link belongs to a value and not to an object, it
    * changes along with the value: `bounds.width` when `bounds` does.
    */
    static string isSource(string path)
    {
        immutable names = linksOf(path).idup;

        string result = "announces!(typeof(this), " ~ dStringLiteral(names[0]) ~ ")";
        string owner = names[0];

        foreach (name; names[1 .. $])
        {
            immutable type = "typeof(" ~ owner ~ ")";

            result = "(is(" ~ type ~ ") && (announces!(" ~ type ~ ", " ~ dStringLiteral(name)
                   ~ ") || juiceIsCopy!(" ~ type ~ ") && " ~ result ~ "))";
            owner ~= "." ~ name;
        }

        return result;
    }

   /*
    * A property assigned from a name this compiler invented -- a nested
    * object, or an array it just filled in.
    *
    * The value is passed as an argument, because it exists only here: there is
    * no lexeme that could stand for it, and juiceLiteral would look for the
    * name in its own module.  juiceValue applies the same conversion rule to
    * the type the value already has, so a converter taking an object or an
    * array is reached by exactly the route a converter taking a string is.
    *
    * Which of the two is used is decided by what this compiler is holding --
    * a lexeme or a name it made up -- and never by what the target type is.
    * The generator knows nothing about types, and this is where that shows.
    */
    string assignBuilt(string target, string valueExpr)
    {
        return target ~ " = juiceValue!(typeof(" ~ target ~ "))(" ~ valueExpr ~ ");";
    }

   /*
    * An array assigned to a property, or put into the container that is there.
    *
    * Which of the two it is depends on the type of the property, so both are
    * written out and the choice is made where the types are.
    */
    string assignArray(string target, string valueExpr)
    {
        return "static if (juiceFills!(typeof(" ~ target ~ "), typeof(" ~ valueExpr ~ "))) "
             ~ "juiceFill(" ~ target ~ ", " ~ valueExpr ~ "); "
             ~ "else " ~ assignBuilt(target, valueExpr);
    }

   /*
    * The elements an object was given without a property, put into its default
    * one.
    *
    * All at once and when the object closes, because a collection is filled
    * with a whole array.  So they may stand among the properties in any order;
    * between themselves they keep the order they were written in.
    *
    * Neither the name of the property nor whether it takes one element or many
    * is known here.  juiceContentOf answers the first where the types are, and
    * for the second both ways are written out, as in assignArray.
    */
    void assignContent(StackItem object)
    {
        immutable type = "typeof(" ~ object.name ~ ")";
        immutable property = "juiceContentOf!(" ~ type ~ ")";
        immutable target = "__traits(getMember, " ~ object.name ~ ", " ~ property ~ ")";
        immutable element = "JuiceElementType!(typeof(" ~ target ~ "))";

        string where(size_t i, string message)
        {
            return message ~ "(__fn, " ~ text(object.contentLines[i], ", ", type, ".stringof");
        }

        immutable first = "\n" ~ lineAt(object.contentLines[0]) ~ "\n";

        _output ~= "static assert(" ~ property ~ ".length, " ~ where(0, "juiceNoContent") ~ "));";

        foreach (name; object.given)
            _output ~= "static assert(" ~ property ~ " != " ~ dStringLiteral(name) ~ ", "
                     ~ where(0, "juiceContentTwice") ~ ", " ~ dStringLiteral(name) ~ "));";

        if (object.content.length > 1)
            _output ~= "static assert(!is(" ~ element ~ " == void), "
                     ~ where(1, "juiceSecondElement") ~ ", " ~ property ~ "));";

        // Braced for the sake of __content, which every object with elements
        // declares: a static if opens no scope of its own.
        _output ~= "{";
        _output ~= "static if (is(" ~ element ~ " == void))" ~ first
                 ~ assignBuilt(target, object.content[0]);
        _output ~= "else {";

        // One by one, though the array would refuse them too: it would name
        // its own line for an element that may stand far below it.
        foreach (i, name; object.content)
            _output ~= "static assert(is(typeof(" ~ name ~ ") : " ~ element ~ "), "
                     ~ where(i, "juiceWrongElement") ~ ", " ~ property ~ ", " ~ element
                     ~ ".stringof, typeof(" ~ name ~ ").stringof));";

        _output ~= element ~ "[] __content = [" ~ object.content.join(",") ~ "];" ~ first
                 ~ assignArray(target, "__content");
        _output ~= "}";
        _output ~= "}";
    }

    string assignAttached(string obj, string owner, string prop, string expr, uint line)
    {
        return "setJuiceProperty(" ~ obj ~ ", getRtti!(" ~ owner
            ~ ")(), " ~ dStringLiteral(prop) ~ ", " ~ expr ~ ", __fn," ~ text(line) ~ ");";
    }

    uint          _objectCount;
    uint          _arrayCount;
    Parser!string _parser;
    string[]      _output;
    StackItem[]   _stack;
}

unittest
{
    import std.traits : hasUDA;
    import cherry.core.multicast;
    
    class AnotherObject {}

    alias TestEventHandler = void delegate();
    class PropertyObject
    {      
        @event auto onTest() { return eventAccessor(&_onTest); }

        this()
        {
            PropertyObject pObj;

            //pragma(msg, JuiceCompiler.loadFromText("PropertyObject => pObj {}", __FILE__, __LINE__));
            mixin(JuiceCompiler.loadFromText("PropertyObject => pObj {}", __FILE__, __LINE__));
            assert(pObj is this);
        }

    private:
        Multicast!TestEventHandler _onTest;
    }

    auto obj = new PropertyObject;
}

/**
 * The D that builds the components a juice file describes, ready to be mixed
 * into the class it configures.
 *
 * Used as `mixin(LoadComponents!("mainwin.juice"));` -- a string mixin, not a
 * template mixin.  What a juice file describes is statements, and a template
 * mixin may only introduce declarations, so `mixin LoadComponents!()` would
 * report a basic type expected where the first property name stands.
 *
 * **Inside a member of the class being configured**, because the markup's root
 * object is `this`: a constructor is the usual place, and the compiler says so
 * itself if the mixin lands anywhere else.  The file is read with `import`, so
 * its directory has to be on -J.
 */
template LoadComponents(string fileName)
{
    enum LoadComponents = JuiceCompiler.loadFromText(import(fileName), fileName);
}
