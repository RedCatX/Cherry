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
    import std.array : join;

    static string loadFromText(string text, string filename, uint startLine = 1)
    {
        auto compiler = JuiceCompiler(text, filename, startLine);
        compiler.run();
        return compiler._output.join("\n");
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
        import std.range : empty;
            

        uint objectCount = 0;
        uint arrayCount = 0;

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
        _output ~= "enum __fn = " ~ dStringLiteral(_parser.file) ~ ";";
        _output ~= "static assert(is(typeof(this)), juiceError(__fn, 1, " ~
                   dStringLiteral("juice must be compiled inside a class member; put "
                                  ~ "`mixin(LoadComponents!\"" ~ _parser.file
                                  ~ "\")` in a constructor") ~ "));";

        void verifyObjectType(string type)
        {
            _output ~= "static assert(is(" ~ type ~ " == class), juiceNotAClass(__fn, " ~ 
                                      text(_parser.line, ", ", dStringLiteral(type), "));");
            _output ~= "static assert(!__traits(isAbstractClass, " ~ type ~ "), juiceAbstractClass(__fn, " ~ 
                                      text(_parser.line, ", ", dStringLiteral(type), "));");
        }

        while (_parser.event != ParserEvent.end)
        {
            switch (_parser.event)
            {
                case ParserEvent.startObject:
                    objectCount++;
                    if (_stack.empty) // root object
                    {
                        _stack ~= StackItem(Entity.object, "this", null, _parser.line);

                        if (!_parser.objectType.empty)
                        {
                            verifyObjectType(_parser.objectType);
                            _output ~= "static assert(is(typeof(this) : " ~ _parser.objectType ~ "), juiceError(__fn, " ~ 
                                       text(_parser.line, ", ",
                                            dStringLiteral("root object type mismatch - juice declares `" ~ _parser.objectType ~ 
                                                           "`, but loads from `"), " ~ typeof(this).stringof ~ ", dStringLiteral("`"), "));");
                            if (!_parser.objectName.empty)
                            {
                                _output ~= "static assert(is(typeof(" ~ _parser.objectName ~ ")), juiceNotDeclared(__fn, " ~ 
                                           text(_parser.line, ", ", dStringLiteral(_parser.objectName), "));");
                                _output ~= "static assert(is(typeof(" ~ _parser.objectName ~ ") : typeof(this)), juiceTypeMismatch(__fn, " ~ 
                                           text(_parser.line, ", typeof(", _parser.objectName, ").stringof, typeof(this).stringof));");
                                _output ~= text("#line ", _parser.line, " " ~ dStringLiteral(_parser.file));
                                _output ~= _parser.objectName ~ " = this;";
                            }
                        }
                    }
                    else 
                    {
                        string name = _parser.objectName;
                        string type = _parser.objectType;

                        // An element without a property.  Its class was told
                        // from a property by the missing colon, so a colon
                        // that was forgotten looks the same; say so when the
                        // name gives it away.
                        if (_stack[$-1].entity == Entity.object)
                            _output ~= "static assert(is(" ~ type ~ " == class) || !__traits(hasMember, typeof("
                                     ~ _stack[$-1].name ~ "), " ~ dStringLiteral(type) ~ "), juiceMissingColon(__fn, "
                                     ~ text(_parser.line, ", ", dStringLiteral(type), "));");

                        if (type.empty)
                        {
                            name = text("__obj", objectCount);

                            assert(_stack.length >= 2);

                            if (_stack[$-1].entity == Entity.property)
                            {
                                type = text("__T", objectCount);
                                _output ~= "alias " ~ type ~ " = typeof(" ~ _stack[$-2].name ~ "." ~ _stack[$-1].name ~ ");";
                                verifyObjectType(type);
                                _output ~= "static assert(__traits(compiles, new " ~ type ~ "), juiceNoDefaultConstructor(__fn, " ~
                                           text(_parser.line, ", " ~ type ~ ".stringof));");
                                _output ~= text("#line ", _parser.line, " " ~ dStringLiteral(_parser.file));
                                _output ~= "auto " ~ name ~ " = new " ~ type ~ ";";
                            }
                            else if (_stack[$-1].entity == Entity.array)
                            {
                                // startArray already worked the element type
                                // out and left it on the stack item; there is
                                // nothing here to work out again.  The object
                                // joins the elements when it closes, like one
                                // that names its class.
                                type = _stack[$-1].type;

                                _output ~= text("#line ", _parser.line, " " ~ dStringLiteral(_parser.file));
                                _output ~= "auto " ~ name ~ " = new " ~ type ~ ";";
                            }
                        }
                        else
                        {
                            verifyObjectType(_parser.objectType);
                            _output ~= "static assert(__traits(compiles, new " ~ _parser.objectType ~ "), juiceNoDefaultConstructor(__fn, " ~
                                       text(_parser.line, ", ", dStringLiteral(_parser.objectType), "));");

                            if (name.empty)
                            {
                                name = text("__obj", objectCount);
                                _output ~= "auto " ~ name ~ " = new " ~ _parser.objectType ~ ";";
                            }
                            else
                            {
                                _output ~= "static assert(is(typeof(" ~ name ~ ")), juiceNotDeclared(__fn, " ~ 
                                           text(_parser.line, ", ", dStringLiteral(name), "));");
                                _output ~= "static assert(is(typeof(" ~ name ~ ") : " ~ _parser.objectType ~ "), juiceTypeMismatch(__fn, " ~ 
                                           text(_parser.line, ", typeof(", name, ").stringof, " ~ _parser.objectType ~ ".stringof));");
                                _output ~= text("#line ", _parser.line, " " ~ dStringLiteral(_parser.file));
                                _output ~= name ~ " = new " ~ _parser.objectType ~ ";";
                            }
                        }

                        _stack ~= StackItem(Entity.object, name, null, _parser.line);
                    }
                    break;

                case ParserEvent.endObject:
                    if (_stack[$-1].content.length)
                        assignContent(_stack[$-1]);

                    if (_stack.length > 1)  // not a root object
                    {
                        string objectName = _stack[$-1].name;
                        uint objectLine = _stack[$-1].line;
                        _stack = _stack[0 .. $ - 1];

                        // element without a property: kept until the object it
                        // is in closes, when all of them are known
                        if (_stack[$-1].entity == Entity.object)
                        {
                            _stack[$-1].content ~= objectName;
                            _stack[$-1].contentLines ~= objectLine;
                        }
                        // property value
                        else if (_stack[$-1].entity == Entity.property)
                        {
                            _output ~= text("#line ", _stack[$-1].line, " " ~ dStringLiteral(_parser.file));

                            if (_stack[$-1].owner.empty)
                                _output ~= assignBuilt(_stack[$-2].name ~ "." ~ _stack[$-1].name, objectName);
                            else
                                // set attached property
                                _output ~= assignAttached(_stack[$-2].name, _stack[$-1].owner, _stack[$-1].name, objectName, _stack[$-1].line);

                            _stack = _stack[0 .. $ - 1];
                        }
                        // array item
                        else if (_stack[$-1].entity == Entity.array)
                        {
                            _stack[$-1].elements ~= objectName;
                        }
                        // associative array item
                        else if (_stack[$-1].entity == Entity.key)
                        {
                            _stack[$-1].elements ~= _stack[$-1].name ~ " : " ~ objectName;
                            _stack = _stack[0 .. $ - 1];
                        }
                    }
                    else
                        // root object
                        _stack = _stack[0 .. $ - 1];

                    break;

                case ParserEvent.startArray:
                    {
                        string elementType = text("__E", ++arrayCount);
                        string propName;

                        _output ~= "alias " ~ elementType ~ " = " ~ elementTypeExpr(propName) ~ ";";
                        _output ~= "static assert(!is(" ~ elementType ~ " == void), juiceNotContainer(__fn, " ~
                                                  text(_parser.line, ", ", dStringLiteral(propName), "));");

                        // Named here, by the number this array opened with.
                        // By the time it closes the count has moved on to
                        // whatever was nested inside it.
                        _stack ~= StackItem(Entity.array, text("__arr", arrayCount),
                                            elementType, _parser.line, false);
                    }
                    break;

                case ParserEvent.endArray:
                    {
                        assert(_stack.length >= 3); // minimal patch: object -> property -> array
                        assert(_stack[$-1].entity == Entity.array);

                        // Named, and declared with the element type the array
                        // was opened with, rather than pasted into whatever
                        // comes next.
                        //
                        // The type is the point: `[b1, b2]` of a derived class
                        // infers an array *of that class*, and D does not let
                        // one of those stand in for an array of the base --
                        // rightly, since writing a base into it would be
                        // unsound.  Declaring the element type converts each
                        // element on the way in, where it is still safe.
                        string name = _stack[$-1].name;

                        _output ~= _stack[$-1].type ~ "[] " ~ name ~ " = ["
                                 ~ _stack[$-1].elements.join(",") ~ "];";

                        _stack = _stack[0 .. $ - 1];

                        if (_stack[$-1].entity == Entity.property)
                        {
                            _output ~= text("#line ", _stack[$-1].line, " " ~ dStringLiteral(_parser.file));
                            if (_stack[$-1].owner.empty)
                                _output ~= assignArray(_stack[$-2].name ~ "." ~ _stack[$-1].name, name);
                            else
                                _output ~= assignAttached(_stack[$-2].name, _stack[$-1].owner, _stack[$-1].name, name, _stack[$-1].line);

                            _stack = _stack[0 .. $ - 1];
                        }
                        else if (_stack[$-1].entity == Entity.array)
                            _stack[$-1].elements ~= name;
                    }
                    break;

                case ParserEvent.key:
                    // TODO: check for associative array
                    // TODO: check key type (???)
                    break;

                case ParserEvent.value:
                    assert(_stack.length >= 2); // minimal patch: object -> property -> value

                    // An element of an array converts to the element type the
                    // array was opened with, by the same channel a property
                    // value takes -- it is a lexeme either way.
                    if (_stack[$-1].entity == Entity.array)
                    {
                        _stack[$-1].elements ~= "juiceLiteral!(" ~ _stack[$-1].type
                                              ~ ", " ~ dStringLiteral(_parser.value.text) ~ ")";
                    }
                    else if (_stack[$-1].entity == Entity.property)
                    {
                        _output ~= text("#line ", _stack[$-1].line, " " ~ dStringLiteral(_parser.file));

                        immutable kind = _parser.value.type;
                        immutable bound = kind == ValueToken.Type.binding
                                       || kind == ValueToken.Type.doubleBinding
                                       || kind == ValueToken.Type.expressionBinding;

                        if (bound)
                        {
                            _output ~= assignBinding(_stack[$-2].name, _stack[$-1].owner,
                                                     _stack[$-1].name, _stack[$-1].line);
                        }
                        else if (_stack[$-1].owner.empty)
                            _output ~= assignLiteral(_stack[$-2].name, _stack[$-1].name, _parser.value.text);
                        else
                            _output ~= assignAttached(_stack[$-2].name, _stack[$-1].owner, _stack[$-1].name, _parser.value.text, _stack[$-1].line);

                        // The property is done with -- endObject and endArray
                        // pop theirs the same way, and without this the next
                        // property in the object finds one still open.
                        _stack = _stack[0 .. $ - 1];
                    }
                    break;

                case ParserEvent.property:
                    {
                        // Properties may be only inside object
                        assert(!_stack.empty() && _stack[$-1].entity == Entity.object);

                        string propertyName = _parser.property;
                        
                        // A dot makes it an attached property: everything before
                        // the last one is the type that registered it, the rest is
                        // the name it registered.  Nothing else in the grammar puts
                        // a dot in a property name.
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
                    break;

                default:
                    assert(false, "Not implemented yet");
                    break;
            }

            _parser.next();
        }

        _output ~= "}";
    }

private:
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
    * A property assigned from something the markup spelled out.
    *
    * The lexeme travels as a template argument and is restored inside
    * juiceLiteral, which is what keeps the conversion at compile time -- and
    * what limits this to values that stand on their own.  Anything naming
    * something built here goes through assignBuilt instead.
    */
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

        string result;
        string target;

        if (owner.length)
            target = "juiceProperty(getRtti!(" ~ owner ~ ")(), " ~ dStringLiteral(prop)
                   ~ ", __fn, " ~ text(line) ~ ")";
        else
        {
            target = "typeof(" ~ obj ~ ")." ~ prop ~ "Property";
            result = "static assert(__traits(hasMember, typeof(" ~ obj ~ "), "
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
             ~ "bindTo(" ~ obj ~ ", " ~ target
             ~ ", " ~ (twoWay ? "BindingMode.twoWay" : "BindingMode.oneWay")
             ~ ", (ref Trail __trail) => Value(" ~ withPaths(value, path => readPath(path))
             ~ "), " ~ write ~ ");";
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

    string assignLiteral(string obj, string prop, string lexeme)
    {
        return obj ~ "." ~ prop ~ " = juiceLiteral!(typeof(" ~ obj ~ "." ~ prop
             ~ "), " ~ dStringLiteral(lexeme) ~ ");";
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

        immutable first = text("\n#line ", object.contentLines[0], " ",
                               dStringLiteral(_parser.file), "\n");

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
