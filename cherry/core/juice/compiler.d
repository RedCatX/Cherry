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
        // no longer than this because the rest of what it used to carry lives in
        // convert.d as ordinary, testable code.
        //
        // Braced, so the names invented below belong to this mixin alone: two
        // juice files loaded into one constructor would otherwise collide on
        // __obj1.
        _output ~= "{";
        _output ~= "import cherry.core.juice.convert;";
        _output ~= "import cherry.core.rtti : getRtti;";
        _output ~= "import cherry.core.binding;";
        _output ~= "import cherry.core.property : propertyOf;";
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

        verifyObjectType(_parser.objectType, true);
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

        immutable kind = kindHere();

        if (_stack[$-1].entity == Entity.property && _stack[$-1].isTaken)
            refuse(_parser.line, "`" ~ _parser.property ~ "` does not take an object");

        final switch (kind)
        {
            case Kind.plain:
            case Kind.shared_:   startPlain(kind);  break;
            case Kind.style:     startStyle();      break;
            case Kind.template_: startTemplate();   break;
            case Kind.state:     startState();      break;
            case Kind.part:      startPart();       break;
        }
    }

    /// An object that is made on the spot.
    void startPlain(Kind kind)
    {
        string name = _parser.objectName;
        string type = _parser.objectType;

        // An element without a property.  Its class was told from a property by
        // the missing colon, so a colon that was forgotten looks the same; say so
        // when the name gives it away.
        if (_stack[$-1].entity == Entity.object)
        {
            if (isDescription(_stack[$-1].kind))
                refuse(_parser.line, (_stack[$-1].kind == Kind.style
                                      ? "a style has properties and states" : "a state has properties only")
                       ~ "; what a control is made of stands in its template");

            _output ~= missingColon(_stack[$-1], type);
        }

        if (type.empty)
        {
            name = text("__obj", _objectCount);

            assert(_stack.length >= 2);

            if (_stack[$-1].entity == Entity.property)
            {
                if (_stack[$-1].owner.length)
                    refuse(_parser.line, "`" ~ _parser.property ~ "` takes an object with its class:"
                           ~ " `" ~ _parser.property ~ ": Something {`");

                type = text("__T", _objectCount);
                _output ~= "alias " ~ type ~ " = " ~ typeOfProperty() ~ ";";
                verifyObjectType(type);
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

        // One element for all the controls would end up in the last of them.
        if (kind == Kind.shared_)
            _output ~= "static assert(!juiceOwns!(typeof(" ~ _stack[home].name ~ "), " ~ type
                     ~ "), juiceMadeOnce(__fn, " ~ text(_parser.line, ", ", type, ".stringof));");

        push(StackItem(Entity.object, name, null, _parser.line), kind);
    }

    void endObject()
    {
        auto object = _stack[$-1];
        _stack = _stack[0 .. $ - 1];

        final switch (object.kind)
        {
            case Kind.plain:
            case Kind.shared_:
                if (object.content.length)
                    assignContent(object);

                // Not for the root object, which is nobody's value.
                if (_stack.length)
                    endValue(object.name, object.line);
                break;

            case Kind.template_:
                // The parts first: whatever is said about one may look at all the
                // others, wherever they are written.
                _output = _output[0 .. object.mark] ~ object.made ~ _output[object.mark .. $];
                endValue(object.name, object.line);
                break;

            case Kind.style:
                endValue(object.name, object.line);
                break;

            case Kind.state:
                break;

            case Kind.part:
                endPart(object);
                break;
        }
    }

    void startProperty()
    {
        // Properties may be only inside object
        assert(!_stack.empty() && _stack[$-1].entity == Entity.object);

        immutable object = _stack[$-1].kind;
        immutable line = _parser.line;
        string name = _parser.property;

        auto property = StackItem(Entity.property, null, null, line);

        // What startStyle and its like have looked ahead for.
        if (name == "target" && (object == Kind.style || object == Kind.template_)
            || name == "basedOn" && object == Kind.style
            || name == "when" && object == Kind.state)
        {
            foreach (given; _stack[$-1].given)
                if (given == name)
                    refuse(line, "`" ~ name ~ "` is there twice");

            _stack[$-1].given ~= name;
            property.name = name;
            property.isTaken = true;
            push(property, object);
            return;
        }

        if (object == Kind.template_)
            refuse(line, "a template has parts and states; what the control itself is like"
                   ~ " is for its style to say, and `" ~ name ~ "` belongs there");

        // A state of a template says which part it means.
        if (object == Kind.state && _stack[home].kind == Kind.template_)
        {
            auto names = linksOf(name);
            property.part = partNamed(names[0]);

            if (property.part.empty || names.length == 1)
                refuse(line, "a state of a template sets the properties of its parts, as in"
                       ~ " `part.property`, and `" ~ name ~ "` begins with the name of none");

            name = name[names[0].length + 1 .. $];
        }

        // A dot makes it an attached property: everything before the last one is
        // the type that registered it, the rest is the name it registered.
        // Nothing else in the grammar puts a dot in a property name.
        size_t dot = name.length;

        foreach (i; 0 .. name.length)
            if (name[i] == '.')
                dot = i;

        if (dot < name.length)
        {
            property.name = name[dot + 1 .. $];
            property.owner = name[0 .. dot];

            if (object == Kind.part && partNamed(property.owner).length)
                refuse(line, "the properties of `" ~ property.owner
                       ~ "` are given where that part is written, or in a state");
        }
        else
        {
            property.name = nameInD(name);
            _stack[$-1].given ~= property.name;
        }

        push(property, object);

        if (property.owner.length)
            return;

        emit(object, "static assert(__traits(hasMember, " ~ typeOfOwner() ~ ", "
                     ~ dStringLiteral(property.name) ~ "), juiceNoMember(__fn, "
                     ~ text(line, ", ", typeOfOwner(), ".stringof, ", dStringLiteral(name), "));"));

        if (isDescription(object))
            _output ~= verifyGiven(property.name, line);
    }

    void startArray()
    {
        if (_stack[$-1].entity == Entity.property && _stack[$-1].isTaken)
            refuse(_parser.line, "`" ~ _parser.property ~ "` does not take an array");

        string elementType = text("__E", ++_arrayCount);
        string propName;

        immutable kind = _stack[$-1].kind;

        // Where parts go into it, they are made before anything else is done.
        emit(kind, "alias " ~ elementType ~ " = " ~ elementTypeExpr(propName) ~ ";");
        emit(kind, "static assert(!is(" ~ elementType ~ " == void), juiceNotContainer(__fn, " ~
                   text(_parser.line, ", ", dStringLiteral(propName), "));"));

        // Named here, by the number this array opened with.  By the time it
        // closes the count has moved on to whatever was nested inside it.
        push(StackItem(Entity.array, text("__arr", _arrayCount), elementType, _parser.line), kind);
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

        immutable declaration = array.type ~ "[] " ~ array.name ~ " = ["
                              ~ array.elements.join(",") ~ "];";

        if (isDescribed(array.kind) && _stack[$-1].entity == Entity.property
            && _stack[$-1].owner.empty)
        {
            // Elements that are parts are in it already, one by one.
            immutable areParts = "juiceOwns!(typeof(" ~ owner() ~ "), " ~ array.type ~ ")";

            if (array.hasLiterals)
                _output ~= "static assert(!" ~ areParts ~ ", juiceWrittenOut(__fn, "
                         ~ text(array.line, ", ", typeOfOwner(), ".stringof, ",
                                dStringLiteral(_stack[$-1].name), ", ", array.type, ".stringof));");

            _output ~= "static if (!" ~ areParts ~ ")";
            _output ~= lineAt(_stack[$-1].line);
            _output ~= "juiceGiveArray!" ~ dStringLiteral(_stack[$-1].name) ~ "(" ~ owner()
                     ~ ", () { " ~ declaration ~ " return " ~ array.name ~ "; });";

            _stack = _stack[0 .. $ - 1];
            return;
        }

        _output ~= declaration;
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
                immutable property = _stack[$-1].name;
                immutable target = owner() ~ "." ~ property;

                _output ~= lineAt(_stack[$-1].line);

                if (!_stack[$-1].owner.empty)
                    _output ~= assignAttached(name, assignBuilt(placeDeclared(), name));
                else if (isDescribed(_stack[$-1].kind))
                    _output ~= "juiceGiveBuilt!" ~ dStringLiteral(property) ~ "(" ~ owner()
                             ~ ", " ~ name ~ ");";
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

            _stack[$-1].hasLiterals = true;
            _stack[$-1].elements ~= valueAs(_stack[$-1].type, _parser.line);
            return;
        }

        if (_stack[$-1].entity != Entity.property)
            return;

        if (!_stack[$-1].isTaken)
        {
            if (!isBinding(_parser.value.type))
                assignValue(_stack[$-1].line);
            else if (isDescribed(_stack[$-1].kind))
                _output ~= describeBinding();
            else if (_stack[$-1].kind == Kind.shared_)
                refuse(_stack[$-1].line, "this object is one for all the controls, so nothing"
                       ~ " in it can be bound");
            else
                _output ~= assignBinding();
        }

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

    /// Has a class checked before one of it is made.
    void verifyObjectType(string type, bool isRoot = false)
    {
        // A class the compiler has worked out goes by a name of its own here,
        // which would say nothing to anybody.
        immutable isImplied = type.length > 2 && type[0 .. 2] == "__";
        immutable name = isImplied ? type ~ ".stringof" : dStringLiteral(type);

        void verify(string condition, string message)
        {
            _output ~= "static assert(" ~ condition ~ ", " ~ message ~ "(__fn, "
                     ~ text(_parser.line, ", ", name, "));");
        }

        verify("is(" ~ type ~ " == class)", "juiceNotAClass");
        verify("!__traits(isAbstractClass, " ~ type ~ ")", "juiceAbstractClass");

        // The root object is there already.
        if (!isRoot)
            verify("__traits(compiles, new " ~ type ~ ")",
                   lastOf(type) == "State" ? "juiceStateAlone" : "juiceNoDefaultConstructor");
    }

    /// An object with a name goes to a variable of the class the code lands in.
    void verifyName(string name, string type)
    {
        _output ~= "static assert(is(typeof(" ~ name ~ ")), juiceNotDeclared(__fn, " ~ 
                   text(_parser.line, ", ", dStringLiteral(name), "));");
        _output ~= "static assert(is(typeof(" ~ name ~ ") : " ~ type ~ "), juiceTypeMismatch(__fn, " ~ 
                   text(_parser.line, ", typeof(", name, ").stringof, " ~ type ~ ".stringof));");
    }

    string missingColon(StackItem object, string type)
    {
        return "static assert(is(" ~ type ~ " == class) || !__traits(hasMember, " ~ typeOf(object)
             ~ ", " ~ dStringLiteral(type) ~ "), juiceMissingColon(__fn, "
             ~ text(_parser.line, ", ", dStringLiteral(type), "));");
    }

    /// Ends the whole thing with a message.
    void refuse(uint line, string message)
    {
        throw new JUICEException(_parser.file, line, "Juice Error: " ~ message);
    }

    /// Has the D compiler take what follows for this line of the juice file.
    string lineAt(uint line)
    {
        return text("#line ", line, " ", dStringLiteral(_parser.file));
    }

   /*
    * A value of the innermost property that is given once: a literal, or what a
    * name stands for.
    *
    * The two take different ways.  A literal goes by its spelling, so that the
    * build can tell a wrong one; a name means something only here, where the code
    * lands, and is a value when the property gets it.
    */
    void assignValue(uint line)
    {
        const value = _parser.value;
        immutable isNamed = value.names.length != 0;
        immutable property = _stack[$-1].name;

        if (isNamed)
            _output ~= verifyNames(value, line);

        _output ~= lineAt(line);

        if (_stack[$-1].owner.length)
            _output ~= assignAttached(isNamed ? named(value, line) : value.text,
                                      placeDeclared() ~ " = "
                                      ~ valueAs("typeof(" ~ placeDeclared() ~ ")", line) ~ ";");
        else if (isDescribed(_stack[$-1].kind))
            _output ~= isNamed
                ? "juiceGiveBuilt!" ~ dStringLiteral(property) ~ "(" ~ owner() ~ ", "
                    ~ named(value, line) ~ ");"
                : "juiceGive!(" ~ dStringLiteral(property) ~ ", " ~ dStringLiteral(value.text)
                    ~ ")(" ~ owner() ~ ");";
        else
            _output ~= owner() ~ "." ~ property ~ " = " ~ valueAs(typeOfProperty(), line) ~ ";";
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
        string[] paths;

        foreach (name; value.names)
            paths ~= pathHere(pathInD(value.text[name.start .. name.start + name.length]));

        return "juiceThere(" ~ withPaths(value, paths) ~ ", __fn, "
             ~ text(line, ", ", dStringLiteral(value.text)) ~ ")";
    }

    /// Has every name in it checked.
    string verifyNames(const ValueToken value, uint line)
    {
        string result;

        foreach (name; value.names)
        {
            immutable path = value.text[name.start .. name.start + name.length];

            if (partNamed(linksOf(path)[0]).length)
                refuse(line, "`" ~ linksOf(path)[0] ~ "` is a part, another one for each control;"
                       ~ " what is said of it is bound: `@" ~ path ~ "`");

            result ~= "static assert(is(typeof(" ~ pathHere(pathInD(path)) ~ ")), juiceNoPath(__fn, "
                    ~ text(line, ", ", dStringLiteral(path)) ~ "));";
        }

        return result;
    }

   /*
    * Styles, templates and what is in them.
    *
    * They are no objects to be assigned to but descriptions, and what comes out is
    * what a program would write: `new Style.For!Button`, `style.when(...)`,
    * `look.add!Border("border")`.  A binding there is a function that is given
    * the control, `__b` in the generated code, so its names are those of the
    * control's properties and, in a template, of the parts.
    *
    * Three words make the difference, and they are the only class names known
    * here.  Whether `Style` is the class it should be shows where the types are.
    */

    /// What kind of object the parser has come to.
    Kind kindHere()
    {
        string word = lastOf(_parser.objectType);

        // Without a class the property says what it is.
        if (word.empty && _stack[$-1].entity == Entity.property && _stack[$-1].owner.empty)
            word = wordOf(_stack[$-1].name);

        if (word == "Style")
            return Kind.style;
        if (word == "Template")
            return Kind.template_;

        immutable around = _stack[$-1].kind;

        if (word == "State" && _stack[$-1].entity == Entity.object
            && (around == Kind.style || around == Kind.template_))
            return Kind.state;

        final switch (around)
        {
            case Kind.plain:
                return Kind.plain;

            case Kind.style:
            case Kind.state:
            case Kind.shared_:
                return Kind.shared_;

            case Kind.template_:
                return Kind.part;

            case Kind.part:
                return _stack[$-1].entity == Entity.property && _stack[$-1].owner.length
                    ? Kind.shared_ : Kind.part;
        }
    }

    /// The class that a property of this name takes, if it is one of the three.
    static string wordOf(string property)
    {
        return property == "style" ? "Style" : property == "template_" ? "Template" : null;
    }

    /// Whether what is said of the object is for others to have.
    static bool isDescription(Kind kind)
    {
        return kind == Kind.style || kind == Kind.state;
    }

    /// ditto, or may be.  Of an object in a template that shows where the types
    /// are: an element is a part of it, and a brush is a brush.
    static bool isDescribed(Kind kind)
    {
        return isDescription(kind) || kind == Kind.part;
    }

    void startStyle()
    {
        verifyValue("style");

        immutable line = _parser.line;
        immutable name = text("__obj", _objectCount);
        auto target = findAhead("target");
        auto base = findAhead("basedOn");

        string control = nameIn(target, "a class");
        if (control.empty)
        {
            if (_stack[$-1].entity != Entity.property || _stack[$-1].name != "style")
                refuse(line, "a style says what it is for: `target: Button`");

            control = typeOfOwner();
        }

        startDescription(name, "Style", control, target);

        string argument = nameIn(base, "the name of a style");
        if (argument.length)
        {
            _output ~= "static assert(is(typeof(" ~ argument ~ ")), juiceNoPath(__fn, "
                     ~ text(base.line, ", ", dStringLiteral(argument)) ~ "));";
            argument = "juiceThere(" ~ argument ~ ", __fn, "
                     ~ text(base.line, ", ", dStringLiteral(argument)) ~ ")";
        }

        makeDescription(name, argument);
        push(StackItem(Entity.object, name, null, line), Kind.style);
        _stack[$-1].home = _stack.length - 1;
        _stack[$-1].control = "__C" ~ name;
    }

    void startTemplate()
    {
        verifyValue("template");

        immutable line = _parser.line;
        immutable name = text("__obj", _objectCount);
        auto target = findAhead("target");

        string control = nameIn(target, "a class");
        if (control.empty)
        {
            if (_stack[$-1].entity != Entity.property || _stack[$-1].name != "template_")
                refuse(line, "a template says what it is for: `target: Button`");

            control = typeOfOwner();
        }

        startDescription(name, "Template", control, target);
        makeDescription(name, null);

        auto parts = partsAhead();
        push(StackItem(Entity.object, name, null, line), Kind.template_);
        _stack[$-1].home = _stack.length - 1;
        _stack[$-1].control = "__C" ~ name;
        _stack[$-1].parts = parts;
        _stack[$-1].mark = _output.length;
    }

    /// Both are values, and a value has a place to go to.
    void verifyValue(string word)
    {
        if (_stack[$-1].entity == Entity.object && _stack[$-1].kind != Kind.plain)
            refuse(_parser.line, "a " ~ word ~ " needs the property it is for");
    }

    /// The names for the class it is for and for its own class.
    void startDescription(string name, string word, string control, Ahead target)
    {
        immutable line = target.isThere ? target.line : _parser.line;
        immutable type = _parser.objectType.empty ? typeOfProperty() : _parser.objectType;

        _output ~= "static assert(is(" ~ control ~ " == class), juiceNotAClass(__fn, "
                 ~ text(line, ", ", dStringLiteral(control)) ~ "));";
        _output ~= "alias __C" ~ name ~ " = " ~ control ~ ";";
        _output ~= "static assert(is(" ~ type ~ " == class), juiceNotAClass(__fn, "
                 ~ text(_parser.line, ", ", dStringLiteral(type)) ~ "));";
        _output ~= "static assert(__traits(compiles, " ~ type ~ ".For!(__C" ~ name
                 ~ ")), juiceNotDescribable(__fn, "
                 ~ text(line, ", ", dStringLiteral(word), ", __C", name, ".stringof));");
        _output ~= "alias __S" ~ name ~ " = " ~ type ~ ".For!(__C" ~ name ~ ");";

        // Where it is the style or the template of something, it has to be for that.
        if (target.isThere && _stack[$-1].entity == Entity.property
            && wordOf(_stack[$-1].name) == word)
            _output ~= "static assert(is(" ~ typeOfOwner() ~ " : __C" ~ name ~ "), juiceForAnother(__fn, "
                     ~ text(line, ", ", dStringLiteral(word), ", __C", name, ".stringof, ", typeOfOwner(), ".stringof));");

        if (_parser.objectName.length)
            verifyName(_parser.objectName, type);
    }

    void makeDescription(string name, string arguments)
    {
        _output ~= lineAt(_parser.line);
        _output ~= "auto " ~ name ~ " = new __S" ~ name ~ "(" ~ arguments ~ ");";

        if (_parser.objectName.length)
            _output ~= _parser.objectName ~ " = " ~ name ~ ";";
    }

    void startState()
    {
        immutable line = _parser.line;
        immutable name = text("__obj", _objectCount);
        auto when = findAhead("when");

        if (_parser.objectName.length)
            refuse(line, "a state has no name");
        if (!when.isThere)
            refuse(line, "a state says when it is on: `when: @isPressed`");
        if (!isBinding(when.value.type))
            refuse(when.line, "a state is on when something is so: `when: @isPressed`");

        immutable parent = _stack[$-1].name;

        push(StackItem(Entity.object, name, null, line), Kind.state);

        _output ~= verifyPaths(when.value, when.line);
        _output ~= lineAt(when.line);
        _output ~= "auto " ~ name ~ " = " ~ parent ~ ".when((__b) => juiceBound!bool("
                 ~ describedText(when.value) ~ "));";
    }

   /*
    * An object in a template.
    *
    * If it is an element it becomes a part, put to where it was written; anything
    * else is a value for one, and made on the spot.  Which of the two it is shows
    * where the types are, so both are written out, here and wherever something is
    * said of it.
    */
    void startPart()
    {
        immutable line = _parser.line;
        immutable given = _parser.objectName;
        immutable name = given.length ? partNamed(given) : text("__obj", _objectCount);
        immutable inObject = _stack[$-1].entity == Entity.object;
        immutable isTop = _stack[$-1].kind == Kind.template_;

        // The object it is in, and as D the name of the property it goes to.
        size_t around = _stack.length - 1;
        while (_stack[around].entity != Entity.object)
            --around;

        immutable parent = _stack[around].name;
        immutable parentType = "juiceDescribed!(typeof(" ~ parent ~ "))";
        string property;

        if (inObject)
            property = "juiceContentOf!(" ~ parentType ~ ")";
        else
            property = dStringLiteral(_stack[around + 1].name);

        string type = _parser.objectType;

        if (type.empty)
        {
            type = "__T" ~ name;
            emit(Kind.part, "alias " ~ type ~ " = "
                          ~ (_stack[$-1].entity == Entity.array ? _stack[$-1].type : typeOfProperty()) ~ ";");
        }

        void verify(string condition, string message)
        {
            emit(Kind.part, "static assert(" ~ condition ~ ", " ~ message ~ ");");
        }

        if (isTop)
        {
            if (_stack[$-1].content.length)
                refuse(line, "a template has one part that all the others are in, and this is"
                       ~ " the second");
        }
        else if (inObject)
            emit(Kind.part, missingColon(_stack[$-1], type));

        // The same checks as for any object, but in time for the parts.
        immutable before = _output.length;
        verifyObjectType(type);
        foreach (check; _output[before .. $])
            emit(Kind.part, check);
        _output = _output[0 .. before];

        immutable isPart = "juiceOwns!(typeof(" ~ parent ~ "), " ~ type ~ ")";

        if (isTop || given.length)
            verify(isPart, (isTop ? "juiceNotAPart" : "juiceNotNamed") ~ "(__fn, "
                          ~ text(line, ", ", type, ".stringof)"));

        if (!isTop)
        {
            immutable place = "typeof(__traits(getMember, " ~ parentType ~ ".init, " ~ property ~ "))";

            if (inObject)
                verify(property ~ ".length", "juiceNoContent(__fn, "
                       ~ text(line, ", ", parentType, ".stringof)"));
            if (inObject && _stack[$-1].content.length)
                verify("!is(JuiceElementType!(" ~ place ~ ") == void)", "juiceSecondElement(__fn, "
                       ~ text(line, ", ", parentType, ".stringof, ", property, ")"));

            verify("!" ~ isPart ~ " || juiceFitsIn!(" ~ place ~ ", " ~ type ~ ")",
                   "juiceWrongElement(__fn, " ~ text(line, ", ", parentType, ".stringof, ", property,
                   ", ", place, ".stringof, ", type, ".stringof)"));
        }

        immutable argument = given.length ? dStringLiteral(given) : "null";

        emit(Kind.part, lineAt(line));
        if (isTop)
            emit(Kind.part, "auto " ~ name ~ " = " ~ parent ~ ".add!(" ~ type ~ ")(" ~ argument ~ ");");
        else
        {
            emit(Kind.part, "static if (" ~ isPart ~ ") auto " ~ name ~ " = " ~ parent ~ ".add!("
                          ~ type ~ ", " ~ property ~ ")(" ~ argument ~ ");");
            emit(Kind.part, "else auto " ~ name ~ " = new " ~ type ~ ";");
        }

        push(StackItem(Entity.object, name, null, line), Kind.part);
    }

    void endPart(StackItem object)
    {
        immutable isPlain = "juiceIsPlain!(typeof(" ~ object.name ~ "))";

        // Parts have found their places by themselves.
        if (object.content.length)
        {
            _output ~= "static if (" ~ isPlain ~ ") {";
            assignContent(object);
            _output ~= "} else {";
            verifyContentOnce(object, typeOf(object));
            _output ~= "}";
        }

        if (_stack[$-1].entity == Entity.property)
            _output ~= "static if (" ~ isPlain ~ ")";

        endValue(object.name, object.line);
    }

    /// Something that stands ahead in the object that has just begun.
    static struct Ahead
    {
        bool       isThere;
        ValueToken value;
        uint       line;
    }

   /*
    * Finds a property of the object that has just begun, for what has to be known
    * before anything else in it is.
    */
    Ahead findAhead(string name)
    {
        auto ahead = _parser.save;
        uint depth = 1;

        while (depth)
        {
            ahead.next();

            if (ahead.event == ParserEvent.startObject || ahead.event == ParserEvent.startArray)
                ++depth;
            else if (ahead.event == ParserEvent.endObject || ahead.event == ParserEvent.endArray)
                --depth;
            else if (ahead.event == ParserEvent.property && depth == 1 && ahead.property == name)
            {
                immutable line = ahead.line;
                ahead.next();

                // Anything but a value is refused when it is its turn.
                if (ahead.event == ParserEvent.value)
                    return Ahead(true, cast() ahead.value, line);

                return Ahead();
            }
        }

        return Ahead();
    }

    /// The names of all the parts of the template that has just begun.
    string[] partsAhead()
    {
        auto ahead = _parser.save;
        uint depth = 1;
        uint closed;
        string property;
        string[] found;

        while (depth)
        {
            ahead.next();

            if (ahead.event == ParserEvent.startObject)
            {
                ++depth;

                // What is inside of these has names of its own, or none.
                string word = lastOf(ahead.objectType);
                if (word.empty)
                    word = wordOf(nameInD(property));

                if (!closed && (word == "Style" || word == "Template" || word == "State"))
                    closed = depth;

                if (!closed && ahead.objectName.length)
                {
                    foreach (known; found)
                        if (known == ahead.objectName)
                            refuse(ahead.line, "there is a part named `" ~ known ~ "` already");

                    found ~= ahead.objectName;
                }
            }
            else if (ahead.event == ParserEvent.endObject)
            {
                if (closed == depth)
                    closed = 0;
                --depth;
            }

            property = ahead.event == ParserEvent.property ? ahead.property : null;
        }

        return found;
    }

    /// The variable of a part in the template at hand, or null if there is none.
    string partNamed(string name)
    {
        foreach (known; _stack[home].parts)
            if (known == name)
                return "__part" ~ _stack[home].name ~ "_" ~ name;

        return null;
    }

    /// The name that a property of a description has instead of a value.
    string nameIn(Ahead ahead, string wanted)
    {
        if (!ahead.isThere)
            return null;

        if (ahead.value.type != ValueToken.Type.identifier)
            refuse(ahead.line, "this takes " ~ wanted);

        return pathInD(ahead.value.text);
    }

    /// Whether a description can have the property.
    string verifyGiven(string property, uint line)
    {
        return "static assert(isSettableOf!(" ~ typeOfOwner() ~ ", " ~ dStringLiteral(property)
             ~ "), juiceNotGiven(__fn, " ~ text(line, ", ", typeOfOwner(), ".stringof, ",
                                               dStringLiteral(property)) ~ "));";
    }

    /// The innermost property of a description, given as a function of the control.
    string describeBinding()
    {
        immutable property = _stack[$-1].name;
        immutable line = _stack[$-1].line;
        const value = _parser.value;

        if (value.type == ValueToken.Type.doubleBinding)
            refuse(line, "`@@` goes both ways, and in a style or a template a value has one way:"
                   ~ " from the control");

        // An object in a template that is no part is made once, for everybody.
        string result = "static assert(!juiceIsPlain!(typeof(" ~ owner()
                      ~ ")), juiceSharedBinding(__fn, " ~ text(line, ", ", typeOfOwner(), ".stringof));\n");

        if (_stack[$-1].owner.length)
            return result ~ verifyPaths(value, line) ~ "\n" ~ lineAt(line) ~ "\n"
                 ~ "{ auto __p = " ~ attachedProperty() ~ "; " ~ owner()
                 ~ ".set(__p, (__b) => juiceBoxed(__p, " ~ describedText(value) ~ ", __fn, "
                 ~ text(line) ~ ")); }";

        return result ~ verifyGiven(property, line) ~ "\n" ~ verifyPaths(value, line)
             ~ "\n" ~ lineAt(line) ~ "\n"
             ~ owner() ~ ".opDispatch!" ~ dStringLiteral(property) ~ "((__b) => juiceBound!("
             ~ typeOfProperty() ~ ")(" ~ describedText(value) ~ "));";
    }

    /// The text of a binding in a description, reading from the control.
    string describedText(const ValueToken value)
    {
        string[] readings;

        foreach (name; value.names)
        {
            immutable path = value.text[name.start .. name.start + name.length];
            immutable first = linksOf(path)[0];
            immutable part = partNamed(first);

            immutable control = part.length ? describedPart(part) : _stack[home].control;
            immutable from = part.length ? "__b[" ~ part ~ "]" : "__b";
            immutable rest = pathInD(part.length ? path[first.length + 1 .. $] : path);
            immutable followed = from ~ ".follow!" ~ dStringLiteral(rest) ~ "()";

            string choice;

            if (immutable declared = declaredIn(rest))
                choice = declared.isKeptIn(control) ~ " ? `" ~ from ~ ".followOf!("
                       ~ dStringLiteral(declared.way) ~ ", " ~ declared.by ~ ", "
                       ~ dStringLiteral(declared.name) ~ ")()` : ";

            // Anything but a property of the control is a constant.
            if (part.empty)
                choice ~= "isPropertyOf!(" ~ control ~ ", " ~ dStringLiteral(nameInD(first)) ~ ") ? `"
                        ~ followed ~ "` : `" ~ rest ~ "`";
            else
                choice ~= "`" ~ followed ~ "`";

            readings ~= "mixin(" ~ choice ~ ")";
        }

        return withPaths(value, readings);
    }

    /// The class of a part that has this variable.
    static string describedPart(string part)
    {
        return "juiceDescribed!(typeof(" ~ part ~ "))";
    }

    /// Has every name in it checked: it is a source, or a constant.
    string verifyPaths(const ValueToken value, uint line)
    {
        string result;
        string anySource;

        foreach (name; value.names)
        {
            immutable path = value.text[name.start .. name.start + name.length];
            immutable first = linksOf(path)[0];

            string control = _stack[home].control;
            string rest = path;
            string constant = " || __traits(compiles, { enum __c = " ~ pathInD(path) ~ "; })";

            if (partNamed(first).length)
            {
                if (first.length == path.length)
                    refuse(line, "`" ~ first ~ "` is a part; name a property of it");

                control = describedPart(partNamed(first));
                rest = path[first.length + 1 .. $];
                constant = null;
            }

            string source = "juiceIsSource!(" ~ control ~ ", " ~ dStringLiteral(pathInD(rest)) ~ ")";

            if (immutable declared = declaredIn(pathInD(rest)))
                source = "(" ~ declared.isKeptIn(control) ~ " ? " ~ declared.isSourceIn(control)
                       ~ " : " ~ source ~ ")";

            result ~= "static assert(" ~ source ~ constant ~ ", juiceNotFollowed!(" ~ control ~ ", "
                    ~ dStringLiteral(pathInD(rest)) ~ ")(__fn, " ~ text(line) ~ "));";
            anySource ~= (anySource.length ? " || " : "") ~ source;
        }

        return result ~ "static assert(" ~ (anySource.length ? anySource : "false")
             ~ ", juiceNoBindingSource(__fn, " ~ text(line, ", ", dStringLiteral(value.text)) ~ "));";
    }

    /// Puts out a line for an object of this kind, which for the parts of a
    /// template comes before everything that is said about them.
    void emit(Kind kind, string line)
    {
        if (kind == Kind.part)
            _stack[home].made ~= line;
        else
            _output ~= line;
    }

    /// The style or template that the innermost item is in or is.
    @property size_t home() const
    {
        return _stack[$-1].home;
    }

    /// Whatever is put on the stack is in the same description as what it is in.
    void push(StackItem item, Kind kind)
    {
        item.kind = kind;
        item.home = home;
        _stack ~= item;
    }

    /// The object that the innermost property belongs to, as D.
    string owner()
    {
        assert(_stack[$-1].entity == Entity.property);

        immutable part = _stack[$-1].part;
        immutable object = _stack[$-2].name;

        return part.length ? object ~ "[" ~ part ~ "]" : object;
    }

    /// Its class.
    string typeOfOwner()
    {
        immutable type = "typeof(" ~ owner() ~ ")";
        return isDescribed(_stack[$-1].kind) ? "juiceDescribed!(" ~ type ~ ")" : type;
    }

    /// The type of the innermost property.
    string typeOfProperty()
    {
        return isDescribed(_stack[$-1].kind)
            ? "typeof(__traits(getMember, " ~ typeOfOwner() ~ ".init, " ~ dStringLiteral(_stack[$-1].name) ~ "))"
            : "typeof(" ~ owner() ~ "." ~ _stack[$-1].name ~ ")";
    }

    /// The class of an object on the stack.
    static string typeOf(StackItem object)
    {
        immutable type = "typeof(" ~ object.name ~ ")";
        return isDescribed(object.kind) ? "juiceDescribed!(" ~ type ~ ")" : type;
    }

    /// The last name of a path.
    static string lastOf(string path)
    {
        foreach_reverse (i, ch; path)
            if (ch == '.')
                return path[i + 1 .. $];

        return path;
    }

   /*
    * The name a member has in D.  One that is a keyword there is written with an
    * underscore after it: `template` in markup is `template_`.
    */
    static string nameInD(string name)
    {
        static immutable keywords = [
            "abstract", "alias", "align", "asm", "assert", "auto", "body", "bool", "break", "byte",
            "case", "cast", "catch", "char", "class", "const", "continue", "dchar", "debug",
            "default", "delegate", "delete", "deprecated", "do", "double", "else", "enum", "export",
            "extern", "final", "finally", "float", "for", "foreach", "foreach_reverse", "function",
            "goto", "if", "immutable", "import", "in", "inout", "int", "interface", "invariant",
            "is", "lazy", "long", "macro", "mixin", "module", "new", "nothrow", "out", "override",
            "package", "pragma", "private", "protected", "public", "pure", "real", "ref", "return",
            "scope", "shared", "short", "static", "struct", "switch", "synchronized", "template",
            "throw", "try", "typeid", "typeof", "ubyte", "uint", "ulong", "union", "unittest",
            "ushort", "version", "void", "wchar", "while", "with"];

        foreach (keyword; keywords)
            if (name == keyword)
                return name ~ "_";

        return name;
    }

    /// The same for every name of a path.
    static string pathInD(string path)
    {
        string result;

        foreach (i, name; linksOf(path))
            result ~= (i ? "." : "") ~ nameInD(name);

        return result;
    }

   /*
    * A path in D that may lead to what a class has declared and another object keeps.
    *
    * `palette.Rating.star` is the colour of that name that Rating has declared, as it
    * is in the palette; in D that is `palette.of!Rating.star`.  Whether it is one of
    * these or just a path shows where the types are, so wherever a path is read both
    * are written out.
    */
    struct Declared
    {
        string way;  // to the object that keeps it
        string by;   // the class
        string name;

        bool opCast(T : bool)() const
        {
            return by.length != 0;
        }

        /// The place itself, as D.
        string place() const
        {
            return way ~ ".of!(" ~ by ~ ")." ~ name;
        }

        /// The condition for it to be one, where the generated code lands.
        string isHere() const
        {
            return "(is(" ~ by ~ " == class) && is(typeof(juiceKeeper(" ~ way ~ "))))";
        }

        /// ditto, in a style or a template for a control of this class.
        string isKeptIn(string control) const
        {
            return "(is(" ~ by ~ " == class) && juiceKeeps!(" ~ keeperIn(control) ~ "))";
        }

        /// The condition for it to be a source there.  The object stays as it is, so
        /// what is there changes when the way to it does.
        string isSourceIn(string control) const
        {
            return "(is(typeof(" ~ keeperIn(control) ~ ".init.of!(" ~ by ~ ")." ~ name
                 ~ ")) && juiceIsSource!(" ~ control ~ ", " ~ dStringLiteral(way) ~ "))";
        }

        private string keeperIn(string control) const
        {
            return "juiceTypeAt!(" ~ control ~ ", " ~ dStringLiteral(way) ~ ")";
        }
    }

    /// What a path is taken apart into, or nothing if it is too short for that.
    static Declared declaredIn(string path)
    {
        auto names = linksOf(path);

        if (names.length < 3)
            return Declared.init;

        immutable by = names[$ - 2], name = names[$ - 1];
        return Declared(path[0 .. $ - by.length - name.length - 2], by, name);
    }

    /// A path in D, as an expression where the generated code lands.
    static string pathHere(string path)
    {
        immutable declared = declaredIn(path);

        return declared
            ? "mixin(" ~ declared.isHere ~ " ? `" ~ declared.place ~ "` : `" ~ path ~ "`)"
            : path;
    }

    /// The object that what is at the end of a path belongs to, in the same way.
    static string ownerHere(string path)
    {
        immutable declared = declaredIn(path);
        immutable owner = path[0 .. $ - lastOf(path).length - 1];

        return declared
            ? "mixin(" ~ declared.isHere ~ " ? `" ~ declared.way ~ "` : `" ~ owner ~ "`)"
            : owner;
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

    /// What an object is to be, and in a property or an array what it is in.
    enum Kind
    {
        plain,      /// Made on the spot, and assigned to.
        style,      /// A description: `Style { ... }`,
        template_,  /// `Template { ... }`
        state,      /// or the `State { ... }` in one of these.
        part,       /// In a template, and a part of it if it is an element.
        shared_     /// Made on the spot as a value in a description, for all.
    }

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
        Kind kind;
        size_t home;      // the place on the stack of the style or template it is in
        string control;   // for these two: the class it is for, as D
        string[] parts;   // for a template: the names of its parts,
        string[] made;    // the code that adds them, and where that goes
        size_t mark;
        string part;      // for properties in its states: the part, as D
        bool isTaken;     // for properties that say something of the description
        bool hasLiterals; // for arrays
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

        auto whole = _stack;
        _stack = whole[0 .. i];
        string result = typeOfProperty();
        _stack = whole;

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
    string assignBinding()
    {
        immutable obj = owner();
        immutable prop = _stack[$-1].name;
        immutable line = _stack[$-1].line;
        const value = _parser.value;
        // No check for a two-way expression: the grammar takes `@@` only with
        // an identifier, so the parser has already refused one.
        immutable twoWay = value.type == ValueToken.Type.doubleBinding;

        string result = lineAt(line) ~ "\n" ~ verifyNotFixed(line);
        string target;

        // What makes a value for it out of what was read.  For an attached property
        // that shows at run time only.
        string convert = "juiceBoxed(__p, ";
        string place = ", __fn, " ~ text(line);

        if (_stack[$-1].owner.length)
        {
            target = attachedProperty();
            result ~= "static assert(!juiceKeeps!(typeof(" ~ obj ~ ")), juiceNotBindableTarget(__fn, "
                   ~ text(line, ", typeof(", obj, ").stringof, ",
                          dStringLiteral(_stack[$-1].owner ~ "." ~ prop)) ~ "));\n";
        }
        else
        {
            convert = "juiceBoxed!(" ~ typeOfProperty() ~ ")(";
            place = null;
            target = "propertyOf!(typeof(" ~ obj ~ "), " ~ dStringLiteral(prop) ~ ")";
            result ~= "static assert(isPropertyOf!(typeof(" ~ obj ~ "), "
                   ~ dStringLiteral(prop) ~ "), juiceNotBindableTarget(__fn, "
                   ~ text(line, ", typeof(", obj, ").stringof, ", dStringLiteral(prop)) ~ "));\n";
        }

        // Which of the names are sources is settled where the types are.  An
        // enum member sits in an expression exactly like a path does, so it is
        // enough for one of them to be something to listen to.
        string anySource;
        string[] readings;

        foreach (name; value.names)
        {
            immutable path = pathInD(value.text[name.start .. name.start + name.length]);
            readings ~= readPath(path);

            result ~= "static assert(is(typeof(" ~ pathHere(path) ~ ")), juiceNoPath(__fn, "
                    ~ text(line, ", ", dStringLiteral(path)) ~ "));\n";

            if (anySource.length)
                anySource ~= " || ";

            anySource ~= isSource(path);
        }

        result ~= "static assert(" ~ (anySource.length ? anySource : "false")
                ~ ", juiceNoBindingSource(__fn, "
                ~ text(line, ", ", dStringLiteral(value.text)) ~ "));\n";

        string write = "null";

        if (twoWay)
        {
            immutable source = pathInD(value.text);

            if (linksOf(source).length > 1)
            {
                immutable from = ownerHere(source);
                result ~= "static assert(!juiceIsFixed!(typeof(" ~ from ~ ")), juiceNotWritable(__fn, "
                        ~ text(line, ", ", dStringLiteral(value.text), ", typeof(", from, ").stringof")
                        ~ "));\n";
            }

            write = "(Value __v) { " ~ source ~ " = __v.get!(typeof(" ~ source ~ ")); }";
        }

        return result
             ~ "{ auto __p = " ~ target ~ "; bindTo(" ~ obj ~ ", __p, "
             ~ (twoWay ? "BindingMode.twoWay" : "BindingMode.oneWay")
             ~ ", (ref Trail __trail) => " ~ convert ~ withPaths(value, readings) ~ place
             ~ "), " ~ write ~ "); }";
    }

   /*
    * Has it checked that what is bound is no part of something that stays as it is,
    * the way a brush in a palette is one.
    *
    * It goes up by the properties that the objects are the values of.  An element
    * that stands in another one is a place of its own.
    */
    string verifyNotFixed(uint line)
    {
        string result;
        size_t i = _stack.length - 2;

        while (i >= 2 && _stack[i - 1].entity != Entity.object)
        {
            do
                --i;
            while (_stack[i].entity != Entity.object);

            result ~= "static assert(!juiceIsFixed!(typeof(" ~ _stack[i].name
                    ~ ")), juiceFixedBinding(__fn, " ~ text(line, ", typeof(", owner(), ").stringof, typeof(",
                                                            _stack[i].name, ").stringof));\n");
        }

        return result;
    }

    /// The text of a binding with something else in place of every name in it.
    static string withPaths(const ValueToken value, string[] replacements)
    {
        string result;
        size_t end;

        foreach (i, name; value.names)
        {
            result ~= value.text[end .. name.start] ~ replacements[i];
            end = name.start + name.length;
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

        if (immutable declared = declaredIn(path))
            result ~= declared.isHere ~ " ? "
                    ~ dStringLiteral("__trail.followOf!(" ~ declared.by ~ ", " ~ dStringLiteral(declared.name)
                                     ~ ")(" ~ readPath(declared.way) ~ ")") ~ " : ";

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

        if (immutable declared = declaredIn(path))
            return "(" ~ declared.isHere ~ " ? " ~ isSource(declared.way) ~ " : " ~ result ~ ")";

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

        verifyContentOnce(object, type);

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

    /// Elements without a property are for the default one, so nobody else may set it.
    void verifyContentOnce(StackItem object, string type)
    {
        foreach (name; object.given)
            _output ~= "static assert(juiceContentOf!(" ~ type ~ ") != " ~ dStringLiteral(name)
                     ~ ", juiceContentTwice(__fn, " ~ text(object.contentLines[0], ", ", type,
                     ".stringof, ", dStringLiteral(name)) ~ "));";
    }

   /*
    * Gives the innermost property, which has the name of a class before its own, its
    * value.
    *
    * It is an attached one, or in an object that keeps what classes declare one of
    * those: `Rating.star` in a palette.  For these there is a statement of its own,
    * as they have a type to convert the value to.
    */
    string assignAttached(string expr, string assignDeclared)
    {
        immutable line = _stack[$-1].line;
        immutable by = _stack[$-1].owner;
        immutable name = _stack[$-1].name;

        return "static if (juiceKeeps!(typeof(" ~ owner() ~ "))) {\n"
             ~ "static assert(is(typeof(" ~ placeDeclared() ~ ")), juiceNoMember(__fn, "
             ~ text(line, ", typeof(", owner(), ").stringof, ", dStringLiteral(by ~ "." ~ name)) ~ "));\n"
             ~ lineAt(line) ~ "\n" ~ assignDeclared ~ "\n} else\n" ~ lineAt(line) ~ "\n"
             ~ "setJuiceProperty(" ~ owner() ~ ", getRtti!(" ~ by ~ ")(), " ~ dStringLiteral(name)
             ~ ", " ~ expr ~ ", __fn," ~ text(line) ~ ");";
    }

    /// The innermost property as one that a class has declared.
    string placeDeclared()
    {
        return Declared(owner(), _stack[$-1].owner, _stack[$-1].name).place;
    }

    /// The same property by itself.
    string attachedProperty()
    {
        return "juiceProperty(getRtti!(" ~ _stack[$-1].owner ~ ")(), " ~ dStringLiteral(_stack[$-1].name)
             ~ ", __fn, " ~ text(_stack[$-1].line) ~ ")";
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
