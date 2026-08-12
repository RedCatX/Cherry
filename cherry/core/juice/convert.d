module cherry.core.juice.convert;

/*
 * What generated code calls: a value from the markup as a value of the
 * framework.
 *
 * Not what the translator calls.  translator.d writes these names into the D
 * it produces and never invokes them itself, so the two are neighbours that do
 * not import each other -- what links them is the text of a call.  Two things
 * follow, and both are easy to trip over.
 *
 * Everything public here has to be in scope **where the mixin lands**, which is
 * some other module entirely.  The package module is what guarantees that; a
 * caller who imports one module of this package selectively gets generated code
 * that will not compile.
 *
 * And this is where a runtime markup loader will grow: the registry of
 * converters it needs belongs here, wrapping the same `fromJuice` methods
 * juiceLiteral reaches at compile time.
 *
 * It is the only module of the package that knows the framework exists.
 */

import cherry.core.juice.syntax : JUICEException;
import cherry.core.obj : CherryObject;
import cherry.core.property : Property, PropertyRegistry;
import cherry.core.rtti : Rtti, RttiClassType;
import cherry.core.value : Value;

/**
 * A juice literal, restored as a value of the type the property wants -- the
 * type converter of this markup.
 *
 * The translator cannot convert anything itself: it is a string-to-string
 * function and the types of properties do not exist yet when it runs.  So it
 * emits `margin = juiceLiteral!(typeof(margin), "10,5");` and leaves both
 * halves to the D compiler, which is compiling the generated code inside the
 * object it configures -- `typeof` names the property's own type there, and
 * this template turns the lexeme into a value of it.  WPF resolves the same
 * question with TypeConverter objects consulted while XAML loads; here the
 * markup compiles, so its conversions resolve while it compiles, and a bad
 * value breaks the build pointing -- through `#line` -- at the juice file.
 *
 * The lexeme arrives exactly as it stood in the markup, quotes included, and
 * is restored to what it spells in D by mixing it back in.  From there, in
 * order:
 *
 * $(NUMBERED_LIST
 *   * what the lexeme already is converts implicitly -- a number to a number,
 *     a string to a string property -- and passes through untouched;
 *   * a string against an enum names one of its members: `"horizontal"`;
 *   * a string against a type with `static T fromJuice(string)` is handed to
 *     it.  **For a value type the call is forced to compile time**, so a
 *     malformed literal is a build error on the markup line; a class cannot be
 *     built at compile time -- a brush binds to its thread's dispatcher -- so
 *     the reference path constructs when the generated code runs, and pays for
 *     it by reporting garbage only then;
 *   * a number against a type with a **declared** constructor taking it is
 *     built with that constructor: `height: 100` on a row is GridLength(100).
 *     Declared, because D gives every plain struct a field-by-field literal,
 *     and `Color(0.5)` through that would be a "colour" with one red field
 *     rather than a conversion anybody asked for;
 *   * anything else refuses to compile, naming the type and the way in.
 * )
 *
 * `fromJuice` on the type itself, rather than a registry of converters,
 * because a registry is for looking things up at run time and nothing here
 * runs: the target type is written out in the generated code, so the method
 * is found the way any method is.  A future runtime loader wraps the same
 * methods into the registry it will need; nothing about them would change.
 */
template juiceLiteral(T, string lexeme)
{
    // The lexeme as the typed value it spells in D.
    private enum raw = mixin(lexeme);
    private alias R = typeof(raw);

    static if (is(R : T))
    {
        enum T juiceLiteral = raw;
    }
    else static if (is(T == enum) && is(R == string))
    {
        import std.conv : to;
        enum T juiceLiteral = to!T(raw);
    }
    else static if (is(R == string) && is(typeof(T.fromJuice(raw)) == T))
    {
        static if (is(T == class) || is(T == interface))
            @property T juiceLiteral() { return T.fromJuice(raw); }
        else
            enum T juiceLiteral = T.fromJuice(raw);
    }
    else static if (!is(R == string) && __traits(hasMember, T, "__ctor")
                    && is(typeof(T(raw)) == T))
    {
        enum T juiceLiteral = T(raw);
    }
    else
    {
        static assert(false,
            "No way to make a " ~ T.stringof ~ " of the juice value " ~ lexeme
            ~ ".  A type takes conversions by declaring static "
            ~ T.stringof ~ " fromJuice(string), or a constructor from a number.");
    }
}

/**
 * Writes an attached property named by markup: `Grid.row: 1`.
 *
 * An attached property has no accessor to assign to on the object receiving
 * it -- that is what makes it attached -- so the translator cannot write a
 * property expression the way it does for everything else.  What it can write
 * is this: the owner named in the markup, resolved to its type at compile
 * time, and the property name looked up in the registry, which after the
 * naming rule holds exactly the name the markup spells.
 *
 * **Through setValue, not through the owner's static helpers.** `Grid.setRow`
 * is a convenience wrapper over this same call; going through the wrapper
 * would put a naming convention for methods into the translator, when the
 * mechanism every attached property is actually made of takes a property and
 * a value.  Nothing here knows Grid exists.
 *
 * A misspelled owner fails to compile, because the caller spells it
 * `getRtti!Grid()`.  A misspelled property name is caught here and reported
 * with the file and line of the markup that wrote it -- the same coordinates
 * `#line` gives the compiler for everything else.
 *
 * A number is converted to the property's own numeric type first.  It has to
 * be: Value carries the D type it was built from, an int Value against a float
 * property passes the assignability check, and the bits are then read back as
 * a float -- 12 arrives as 1.7e-44.  What is done here is what the compiler
 * would have done in `spacing = 12`, and nothing more; a conversion needing a
 * converter -- a string into a Thickness -- is not attempted, and waits for
 * the runtime converter registry that a runtime markup loader will need.
 */
void setJuiceProperty(V)(CherryObject target,
                         immutable(RttiClassType) owner,
                         string name,
                         V value,
                         string file,
                         uint line)
{
    auto property = PropertyRegistry.get().find(owner, name);

    if (property is null)
        throw new JUICEException(file, line,
            owner.name ~ " has no property named '" ~ name ~ "'");

    static if (__traits(isArithmetic, V) && !is(V == bool))
    {
        target.setValue(property, numericValue(property.type, value, file, line));
    }
    else
    {
        target.setValue(property, Value(value));
    }
}

/*
 * A number as a Value of the type asked for.
 *
 * Only the widths that exist as property types are built; anything else says
 * so rather than storing bytes of one type under the name of another, which is
 * the failure this whole function exists to prevent.
 */
private Value numericValue(V)(immutable(Rtti) type, V value, string file, uint line)
{
    if (type.type == Rtti.Type.Float)
    {
        if (type.size == 4)
            return Value(cast(float) value);
        if (type.size == 8)
            return Value(cast(double) value);
    }
    else if (type.type == Rtti.Type.Integer)
    {
        switch (type.size)
        {
            case 1: return Value(cast(byte)  value);
            case 2: return Value(cast(short) value);
            case 4: return Value(cast(int)   value);
            case 8: return Value(cast(long)  value);
            default: break;
        }
    }

    throw new JUICEException(file, line,
        "cannot make a " ~ type.name ~ " out of the number written here");
}

version (unittest)
{
   /*
    * The mechanism is tested on fixtures of its own rather than on the
    * framework's types, so that core keeps proving it without importing a
    * single module above itself.  Each fixture is the smallest thing one
    * branch of the dispatch needs.
    */

    /// A value type with a converter and a declared constructor.
    private struct Span
    {
        float amount = 0;

        this(float amount) pure nothrow @nogc
        {
            this.amount = amount;
        }

        static Span fromJuice(string s)
        {
            import std.conv : to;
            return Span(to!float(s));
        }
    }

    // Fields and no declared constructor: what the field-literal trap looks
    // like.  D would happily build one from a number field by field, and the
    // dispatch must not.
    private struct Bare
    {
        float first = 0;
        float second = 0;
    }

    /// A reference type with a converter -- the path that cannot run at
    /// compile time.
    private class Ink
    {
        string spec;

        this(string spec)
        {
            this.spec = spec;
        }

        static Ink fromJuice(string s)
        {
            return new Ink(s);
        }
    }

    private enum Lean { left, right }
}

unittest
{
    // What already fits passes through untouched, which is what keeps every
    // juice file written before conversion meaning exactly what it meant.
    static assert(juiceLiteral!(string, `"hello"`) == "hello");
    static assert(juiceLiteral!(int, `42`) == 42);
    static assert(juiceLiteral!(float, `800`) == 800.0f, "an int literal fits a float property");
    static assert(juiceLiteral!(float, `12.5`) == 12.5f);
    static assert(juiceLiteral!(int, `0x1F`) == 31, "the lexeme keeps its base");
}

unittest
{
    // A string against an enum names a member, at compile time.
    static assert(juiceLiteral!(Lean, `"right"`) == Lean.right);
    static assert(!__traits(compiles, juiceLiteral!(Lean, `"sideways"`)),
                  "a name the enum does not have is a build error");
}

unittest
{
    // A value type converts at compile time -- the assertion itself is proof,
    // and so is the garbage case being a compile error rather than a throw.
    static assert(juiceLiteral!(Span, `"2.5"`).amount == 2.5f);
    static assert(!__traits(compiles, juiceLiteral!(Span, `"banana"`)));

    // A number reaches the declared constructor.
    static assert(juiceLiteral!(Span, `7`).amount == 7);

    // But never the field-by-field literal D declares on its own: without
    // this refusal a number against Bare would fill `first` and call it a
    // conversion.
    static assert(!__traits(compiles, juiceLiteral!(Bare, `7`)));

    // No converter, no conversion.
    static assert(!__traits(compiles, juiceLiteral!(Bare, `"1,2"`)));
    static assert(!__traits(compiles, juiceLiteral!(int, `"42"`)),
                  "a quoted number is a string, and int declares no converter");
}

unittest
{
    // The reference path constructs when the code runs -- the one branch that
    // cannot fold, because a class is built with new.
    auto ink = juiceLiteral!(Ink, `"#abc"`);
    assert(ink.spec == "#abc");
    assert(juiceLiteral!(Ink, `"#abc"`) !is ink, "made per read, not memoised");
}

unittest
{
    // The generated code really assigns, conversions included -- the whole
    // markup path end to end, on the fixtures above.
    //
    // The one test in this module that reaches across to the translator, and
    // the only reason this module names it anywhere: nothing outside a
    // unittest here calls into it.
    import cherry.core.juice.translator : juiceToD;

    static class Bucket
    {
        string title;
        float width = 0;
        Span span;
        Lean lean;
    }

    auto b = new Bucket;

    with (b)
    {
        mixin(juiceToD(`{ title: "Cherry", width: 800, span: "2.5", lean: "right" }`,
                       "t.juice"));
    }

    assert(b.title == "Cherry");
    assert(b.width == 800);
    assert(b.span.amount == 2.5f);
    assert(b.lean == Lean.right);
}
