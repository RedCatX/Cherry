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
 * What generated code calls for nearly every line of the markup is marked
 * `pragma(inline, false)`.  All of that code is one function, the constructor, and
 * for a theme it has thousands of lines.  The time dmd takes for a function grows
 * much faster than its length, and with all of these put into it a release build
 * of AeroTheme did not end within ten minutes.  It runs once, so a call more or
 * less is nothing.
 *
 * It is the only module of the package that knows the framework exists.
 */

import std.conv : text;
import std.traits : hasUDA;

import cherry.core.binding;
import cherry.core.juice.syntax : JUICEException;
import cherry.core.obj : CherryObject;
import cherry.core.property : Property, PropertyRegistry;
public import cherry.core.property : isPropertyOf, isSettableOf;
import cherry.core.rtti : Rtti, RttiClassType;
import cherry.core.value : Value;

/**
 * The element type of a container, or `void` when the type is not one.
 *
 * What an array in the markup needs before it can be built: `items: [a, b]`
 * has to know what an item is before it can convert one.  Associative arrays
 * answer with their value type, ordinary and static arrays with their element
 * type, and anything with a single `opIndex` with whatever that returns --
 * which is how a container of the framework's own gets to be written in
 * markup without this module knowing its name.
 *
 * Single, not counting `c[]` and `c[a .. b]`: D spells those as overloads of
 * `opIndex` too, and neither of them is a way to one item.
 *
 * What is const in an array is only so for whoever reads it, and an item is still
 * to be made: `const(E)[]` has items that are E.
 *
 * `void` rather than a compile error, so the caller can turn the miss into a
 * message that names the property; see juiceNotContainer.
 */
template JuiceElementType(T)
{
    import std.meta : Filter;
    import std.traits : isStaticArray, Parameters, ReturnType, Unqual;

    // The whole of a container and a slice of it: no argument at all, or the
    // pair of bounds opSlice made.
    enum returnsItem(alias f) = Parameters!f.length > 0
                             && !isStaticArray!(Parameters!f[0]);

    // Associative array first: it also matches the slice test below.
    static if (is(T == V[K], V, K))
        alias JuiceElementType = V;
    else static if (is(T == const(C)[], C))
        alias JuiceElementType = C;
    else static if (is(T : E[], E))
        alias JuiceElementType = E;
    else static if (__traits(hasMember, T, "opIndex"))
    {
        alias overloads = Filter!(returnsItem, __traits(getOverloads, T, "opIndex"));

        static if (overloads.length == 1 && __traits(compiles, ReturnType!(overloads[0])))
            alias JuiceElementType = Unqual!(ReturnType!(overloads[0]));
        else
            alias JuiceElementType = void;
    }
    else
        alias JuiceElementType = void;
}

unittest
{
    static assert(is(JuiceElementType!(int[]) == int));
    static assert(is(JuiceElementType!(int[3]) == int));
    static assert(is(JuiceElementType!(const(int)[]) == int));
    static assert(is(JuiceElementType!(string[int]) == string), "the value type, not the key");

    static struct Box { int opIndex(size_t i) { return 0; } }
    static assert(is(JuiceElementType!Box == int), "a container of one's own");

    static struct Ambiguous
    {
        int opIndex(size_t i) { return 0; }
        string opIndex(string s) { return null; }
    }
    static assert(is(JuiceElementType!Ambiguous == void), "two ways in is no answer");

    static struct Sliced
    {
        int opIndex(size_t i) { return 0; }
        int[] opIndex() { return null; }
        int[] opIndex(size_t[2] bounds) { return null; }
        size_t[2] opSlice(size_t dim : 0)(size_t a, size_t b) { return [a, b]; }
    }
    static assert(is(JuiceElementType!Sliced == int), "a slice is not a way to an item");

    static assert(is(JuiceElementType!int == void));
}

/**
 * Names the default property of a class: where an element goes that the markup
 * writes without saying which property it is for.
 * ---
 * @juiceContent("children") abstract class Panel : Element { ... }
 * ---
 * Then `StackPanel { Button {} }` is `StackPanel { children: [ Button {} ] }`.
 *
 * A derived class has the default property of its base until it declares one of
 * its own.  The property is an ordinary one and stays free to be written by
 * name; whether it takes one element or several is a matter of its type.
 */
struct juiceContent
{
    string property;
}

/// The default property of a class, or an empty string when it has none.
template juiceContentOf(T)
{
    import std.traits : getUDAs;

    // An attribute belongs to the class it is written on and is not inherited,
    // so the bases are asked one after another.
    static if (getUDAs!(T, juiceContent).length)
        enum string juiceContentOf = getUDAs!(T, juiceContent)[0].property;
    else static if (is(T Bases == super) && Bases.length)
        enum string juiceContentOf = juiceContentOf!(Bases[0]);
    else
        enum string juiceContentOf = "";
}

unittest
{
    @juiceContent("items") static class Base { int[] items; }
    static class Derived : Base { }
    @juiceContent("extra") static class Changed : Derived { int extra; }
    static class Last : Changed { }
    static class Plain { }

    static assert(juiceContentOf!Base == "items");
    static assert(juiceContentOf!Derived == "items");
    static assert(juiceContentOf!Changed == "extra");
    static assert(juiceContentOf!Last == "extra", "the nearest declaration counts");
    static assert(juiceContentOf!Plain == "");
}

/*
 * The words for what went wrong, in the markup's own terms.
 *
 * These are called from generated code, inside `static assert` messages, so
 * they run while the caller is being compiled and their result reaches the
 * user as a compiler error naming the juice file and line.  Ordinary functions
 * rather than text the generator emits into every constructor: they depend on
 * nothing but their arguments, so there is no reason for each mixin to carry
 * its own copy -- and here they can be read, and tested, like any other code.
 *
 * No leading underscores.  Two of those mark a name the generator invented in
 * somebody else's scope; these are the framework's, and can be looked up.
 */

/// The shape every message below has: the file and line, then what happened.
string juiceError(string file, uint line, string message)
{
    return text(file, "(", line, "): Juice Error: ", message);
}

/// ditto
string juiceNotAClass(string file, uint line, string type)
{
    return juiceError(file, line, "unknown type or not a class: `" ~ type ~ "`");
}

/// ditto
string juiceAbstractClass(string file, uint line, string type)
{
    return juiceError(file, line, "`" ~ type ~ "` is abstract");
}

/// ditto
string juiceTypeMismatch(string file, uint line, string declared, string actual)
{
    return juiceError(file, line, "object type mismatch - juice declares `"
                      ~ declared ~ "` but module declares `" ~ actual ~ "`");
}

/// ditto
string juiceNotDeclared(string file, uint line, string name)
{
    return juiceError(file, line, "`" ~ name ~ "` not declared in module");
}

/// ditto
string juiceNoDefaultConstructor(string file, uint line, string type)
{
    return juiceError(file, line, "`" ~ type ~ "` has no default constructor");
}

/// ditto
string juiceNotContainer(string file, uint line, string name)
{
    return juiceError(file, line, "`" ~ name ~ "` is not a container");
}

/// ditto
string juiceNoMember(string file, uint line, string owner, string name)
{
    return juiceError(file, line, "`" ~ owner ~ "` has no member `" ~ name ~ "`");
}

/// ditto
string juiceNoContent(string file, uint line, string owner)
{
    return juiceError(file, line, "`" ~ owner ~ "` has no default property;"
                      ~ " name the one this element is for");
}

/// ditto
string juiceContentTwice(string file, uint line, string owner, string name)
{
    return juiceError(file, line, "this element is for `" ~ owner ~ "." ~ name
                      ~ "`, which is also set by name");
}

/// ditto
string juiceSecondElement(string file, uint line, string owner, string name)
{
    return juiceError(file, line, "`" ~ owner ~ "." ~ name
                      ~ "` takes one element, and this is the second");
}

/// ditto
string juiceWrongElement(string file, uint line, string owner, string name,
                         string wanted, string actual)
{
    return juiceError(file, line, "`" ~ owner ~ "." ~ name ~ "` holds `" ~ wanted
                      ~ "`, and this is a `" ~ actual ~ "`");
}

/// ditto
string juiceMissingColon(string file, uint line, string name)
{
    return juiceError(file, line, "`" ~ name ~ "` is a property, not a class:"
                      ~ " write `" ~ name ~ ": {`");
}

/**
 * Whether what a property gives is a value of its own: nothing inside of it
 * changes unless the property does.  Objects can change by themselves, unless
 * their class is marked as `constant`, and so can what is behind a pointer or in
 * an associative array.
 */
enum juiceIsCopy(T) = is(T == immutable) || juiceIsFixed!T
    || !(is(T == class) || is(T == interface) || is(T == U*, U) || is(T == V[K], V, K));

/// Whether an object of this class stays as it is, with everything it is made of.
enum juiceIsFixed(T) = hasUDA!(T, constant);

/// More of the words for what went wrong.
string juiceNotBindableTarget(string file, uint line, string owner, string name)
{
    return juiceError(file, line, "`" ~ owner ~ "." ~ name
                      ~ "` cannot be bound: it is not a registered property");
}

/// ditto
string juiceNoBindingSource(string file, uint line, string path)
{
    return juiceError(file, line, "nothing in `" ~ path ~ "` announces its changes;"
                      ~ " a source is either a registered property or a member"
                      ~ " declared with mixin Bindable");
}

/// ditto
string juiceNoPath(string file, uint line, string path)
{
    return juiceError(file, line, "there is no `" ~ path ~ "` here");
}

unittest
{
    assert(juiceError("main.juice", 7, "something") == "main.juice(7): Juice Error: something");
    assert(juiceNoMember("m.juice", 2, "Window", "titel")
           == "m.juice(2): Juice Error: `Window` has no member `titel`");
    assert(juiceTypeMismatch("m.juice", 3, "Panel", "Button")
           == "m.juice(3): Juice Error: object type mismatch - juice declares `Panel` but module declares `Button`");

    assert(juiceNoContent("m.juice", 4, "TextBlock")
           == "m.juice(4): Juice Error: `TextBlock` has no default property; name the one this element is for");
    assert(juiceContentTwice("m.juice", 5, "Grid", "children")
           == "m.juice(5): Juice Error: this element is for `Grid.children`, which is also set by name");
    assert(juiceSecondElement("m.juice", 6, "Window", "content")
           == "m.juice(6): Juice Error: `Window.content` takes one element, and this is the second");
    assert(juiceWrongElement("m.juice", 7, "Grid", "rows", "RowDefinition", "Button")
           == "m.juice(7): Juice Error: `Grid.rows` holds `RowDefinition`, and this is a `Button`");
    assert(juiceMissingColon("m.juice", 8, "font")
           == "m.juice(8): Juice Error: `font` is a property, not a class: write `font: {`");

    // What a path may lead through without anything to listen to.
    static final class Changing { int value; }
    @constant static class Fixed { int value; }
    static class Derived : Fixed { int other; }

    static assert(juiceIsCopy!int && juiceIsCopy!string && juiceIsCopy!Fixed);
    static assert(juiceIsCopy!(immutable Changing));
    static assert(!juiceIsCopy!Changing && !juiceIsCopy!(int*) && !juiceIsCopy!(int[string]));
    static assert(!juiceIsCopy!Derived, "it may have added something that does change");
    static assert(juiceIsFixed!Fixed && !juiceIsFixed!Changing && !juiceIsFixed!int);

    assert(juiceNotWritable("m.juice", 8, "palette.accent", "Palette")
           == "m.juice(8): Juice Error: `palette.accent` cannot be written to, as a `Palette` stays as it is;"
              ~ " to read it takes one `@`");
    assert(juiceFixedBinding("m.juice", 9, "SolidColorBrush", "Palette")
           == "m.juice(9): Juice Error: this `SolidColorBrush` is in a `Palette`, which stays as it is,"
              ~ " so nothing in it can be bound");

    // They are used inside static assert messages, so they have to run while
    // the caller compiles.
    static assert(juiceNotDeclared("m.juice", 1, "mainWnd")
                  == "m.juice(1): Juice Error: `mainWnd` not declared in module");
}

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
 * is restored to what it spells in D by mixing it back in.  What happens from
 * there is juiceConversion below -- one statement of what becomes what, which
 * this channel shares with juiceValue.
 *
 * **There are two channels, and this is the one for markup text.** Restoring a
 * lexeme means mixing it in, and a mixin inside a template body resolves in
 * *this* module's scope -- so this channel carries only expressions that stand
 * on their own: numbers, strings, enum member names.  An expression naming
 * something the generated code built cannot come this way at all, whatever its
 * type; juiceValue is the channel for those.
 *
 * What this channel buys in exchange is compile time.  A value type is folded
 * with `enum`, so a malformed literal is a build error on the markup line
 * rather than a surprise when the window opens.  A class cannot be folded --
 * a brush binds to its thread's dispatcher -- so the reference path constructs
 * when the generated code runs.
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

    private enum how = juiceConversion!(T, R);

    static if (how == JuiceConversion.identity)
    {
        enum T juiceLiteral = raw;
    }
    else static if (how == JuiceConversion.enumName)
    {
        import std.conv : to;
        enum T juiceLiteral = to!T(raw);
    }
    else static if (how == JuiceConversion.fromJuice)
    {
        static if (is(T == class) || is(T == interface))
            pragma(inline, false) @property T juiceLiteral() { return T.fromJuice(raw); }
        else
            enum T juiceLiteral = T.fromJuice(raw);
    }
    else static if (how == JuiceConversion.construct)
    {
        enum T juiceLiteral = T(raw);
    }
    else static if (how == JuiceConversion.wrap)
    {
        // Not folded, and nothing is lost by that.  Folding is what buys the
        // other branches a build error on a malformed literal, but the lexeme
        // is already folded into `raw` before it gets here, and boxing a value
        // that exists cannot fail -- so there is no error left to hoist.  What
        // there is instead is Value's union storage, which CTFE will not write
        // through; the reference branch above takes this same shape, for its
        // own reason.
        pragma(inline, false) @property T juiceLiteral() { return Value(raw); }
    }
    else
    {
        static assert(false, noConversion!(T, R) ~ "  The markup wrote "
                             ~ lexeme ~ ".");
    }
}

/**
 * A value the generated code already built, as the type the property wants --
 * the other channel of the same converter.
 *
 * **What arrives here is a value, not a spelling.** A nested object and an
 * array are made by the generated code, in the caller's own scope, under names
 * this module has never heard of.  There is no lexeme that could stand for
 * one, and mixing a name in would resolve in the wrong scope even if there
 * were -- so it is passed as an ordinary argument and the rule is applied to
 * the type it already has.
 *
 * That is what makes a converter taking an object or an array reachable at
 * all.  A type declaring `static T fromJuice(Panel)` or
 * `static T fromJuice(Item[])` is found here by exactly the rule that finds
 * `fromJuice(string)` on the other channel; the rule does not know which
 * channel is asking, which is the whole point of there being one rule.
 *
 * What the value channel cannot do is fold.  This is a function call in the
 * constructor being generated, so a converter that refuses reports when the
 * window is built rather than when it is compiled.  A lexeme keeps the
 * compile-time guarantee; a value never had one to lose.
 */
pragma(inline, false)
T juiceValue(T, R)(R source)
{
    enum how = juiceConversion!(T, R);

    static if (how == JuiceConversion.identity)
        return source;
    else static if (how == JuiceConversion.enumName)
    {
        import std.conv : to;
        return to!T(source);
    }
    else static if (how == JuiceConversion.fromJuice)
        return T.fromJuice(source);
    else static if (how == JuiceConversion.construct)
        return T(source);
    else static if (how == JuiceConversion.wrap)
        return Value(source);
    else
        static assert(false, noConversion!(T, R));
}

/**
 * Whether an array in the markup goes *into* the value of a property rather
 * than becoming it.
 *
 * `children: [a, b]` cannot be a conversion.  The collection belongs to its
 * panel, no other can take its place, and the property has no setter to put
 * one there -- so the collection that is already there takes the array as its
 * new content, by the `opAssign` it declares for exactly that.
 *
 * Asked only when no conversion applies: a type that says how it is made from
 * an array means it more.  And only of classes, because a struct read from a
 * property is a copy and filling it would be lost without a word.
 */
template juiceFills(T, R)
{
    enum juiceFills = is(T == class)
                   && juiceConversion!(T, R) == JuiceConversion.none
                   && is(typeof((T container, R items) { container = items; }));
}

/// ditto
void juiceFill(T, R)(T container, R items)
{
    container = items;
}

/**
 * What a binding has read, as the type the property wants.
 *
 * The rule is the one for everything else in the markup, with one addition: a
 * whole number may go to a narrower type.  A literal is checked for that by the
 * compiler, and this can only be when the value is there.
 */
T juiceBound(T, R)(R value)
{
    static if (juiceConversion!(T, R) == JuiceConversion.none && __traits(isIntegral, T)
               && __traits(isIntegral, R) && !is(T == bool) && !is(T == enum))
    {
        import std.conv : to;
        return to!T(value);
    }
    else
        return juiceValue!T(value);
}

/**
 * What a name in the markup stands for, which has to be there by now.
 *
 * `style: quiet` is read once, when it is written, so `quiet` has to be made
 * before that.  Said here, because a null would be taken for no style at all.
 */
R juiceThere(R)(R value, string file, uint line, string name)
{
    static if (is(R == class) || is(R == interface))
    {
        if (value is null)
            throw new JUICEException(file, line, "Juice Error: `" ~ name ~ "` is not there yet;"
                                     ~ " what a name stands for is made before it is used");
    }

    return value;
}

/// What a binding has read, as a Value
Value juiceBoxed(T, R)(R value)
{
    static if (is(T == Value))
        return juiceBound!T(value);
    else
        return Value(juiceBound!T(value));
}

/*
 * Descriptions: styles, templates and what is in them.
 *
 * This module knows them by their shape.  Whatever has a member Described says
 * by it which class it describes, and takes values for the properties of that
 * class by opDispatch and, for those attached to it, by set.  A part of a
 * template has prepare in addition, for what is not a property.  And owns tells
 * of a class that one object of it cannot be a value for all the controls: in a
 * template it becomes a part, and in a style there is no place for it.
 */

/// The class whose properties a description gives; anything else is itself.
template juiceDescribed(R)
{
    static if (is(R.Described))
        alias juiceDescribed = R.Described;
    else
        alias juiceDescribed = R;
}

/// Whether it is an object as such and does not describe another.
enum juiceIsPlain(R) = !is(R.Described);

/// Whether an object of class C belongs to one control only, as an element does.
template juiceOwns(R, C)
{
    static if (__traits(compiles, R.owns!C))
        enum juiceOwns = R.owns!C;
    else
        enum juiceOwns = false;
}

/// Whether a part of class C can be put into a property of type T.
enum juiceFitsIn(T, C) = is(C : T) || is(T == Value) || is(C : JuiceElementType!T);

/**
 * Whether objects of this class keep what other classes have declared, the way a
 * palette keeps colours for controls: `palette.of!Rating.star` in D is
 * `palette.Rating.star` in markup.
 *
 * Such an object stays as it is once it is used, or nobody would hear of a change.
 */
template juiceKeeps(T)
{
    static if (is(T == class) && __traits(hasMember, T, "of"))
        enum juiceKeeps = juiceIsFixed!T && __traits(isTemplate, T.of);
    else
        enum juiceKeeps = false;
}

/// Takes an object that does, so that an expression can be asked whether it is one.
void juiceKeeper(T)(T object)
if (juiceKeeps!T)
{
}

/// The type of what a path from an object leads to, or void when it leads nowhere.
template juiceTypeAt(Owner, string path)
{
    private enum name = firstOfPath(path);

    static if (!__traits(hasMember, Owner, name))
        alias juiceTypeAt = void;
    else
    {
        private alias Link = typeof(__traits(getMember, Owner.init, name));

        static if (name.length == path.length)
            alias juiceTypeAt = Link;
        else
            alias juiceTypeAt = juiceTypeAt!(Link, path[name.length + 1 .. $]);
    }
}

/**
 * Whether a style or a template can go by a path that starts with a property of
 * the control, and has it listened to down to the last link.
 */
enum juiceIsSource(Control, string path) = isPropertyOf!(Control, firstOfPath(path))
    && isHeard!(Control, path);

private template isHeard(Owner, string path, bool isOwnerHeard = false)
{
    enum name = firstOfPath(path);

    static if (!__traits(hasMember, Owner, name))
        enum isHeard = false;
    else
    {
        enum isLinkHeard = announces!(Owner, name) || (isOwnerHeard && juiceIsCopy!Owner);

        static if (name.length == path.length)
            enum isHeard = isLinkHeard;
        else
            enum isHeard = isHeard!(typeof(__traits(getMember, Owner.init, name)),
                                    path[name.length + 1 .. $], isLinkHeard);
    }
}

/// Gives a property the value of a literal, or says in a description that it is
/// to have it.
pragma(inline, false)
void juiceGive(string property, string lexeme, R)(R receiver)
{
    alias C = juiceDescribed!R;
    alias T = typeof(__traits(getMember, C.init, property));

    static if (is(C == R))
        __traits(getMember, receiver, property) = juiceLiteral!(T, lexeme);
    else static if (isSettableOf!(C, property))
        receiver.opDispatch!property(juiceLiteral!(T, lexeme));
    else
        receiver.prepare((C made) {
            __traits(getMember, made, property) = juiceLiteral!(T, lexeme);
        });
}

/// ditto, with a value that is there already
pragma(inline, false)
void juiceGiveBuilt(string property, R, V)(R receiver, V value)
{
    alias C = juiceDescribed!R;
    alias T = typeof(__traits(getMember, C.init, property));

    static if (is(C == R))
        __traits(getMember, receiver, property) = juiceBound!T(value);
    else static if (isSettableOf!(C, property))
        receiver.opDispatch!property(juiceBound!T(value));
    else
        receiver.prepare((C made) {
            __traits(getMember, made, property) = juiceBound!T(value);
        });
}

/// ditto, with an array.  Where it is not kept as a value each control gets an
/// array of its own.
pragma(inline, false)
void juiceGiveArray(string property, R, Make)(R receiver, Make make)
{
    alias C = juiceDescribed!R;
    alias T = typeof(__traits(getMember, C.init, property));

    static void put(C object, typeof(make()) items)
    {
        static if (juiceFills!(T, typeof(items)))
            juiceFill(__traits(getMember, object, property), items);
        else
            __traits(getMember, object, property) = juiceValue!T(items);
    }

    static if (is(C == R))
        put(receiver, make());
    else static if (isSettableOf!(C, property))
        receiver.opDispatch!property(juiceValue!T(make()));
    else
        receiver.prepare((C made) { put(made, make()); });
}

/// The words for what is wrong with them.
string juiceNotDescribable(string file, uint line, string description, string type)
{
    return juiceError(file, line, "there is no `" ~ description ~ "` for `" ~ type ~ "`");
}

/// ditto
string juiceNotGiven(string file, uint line, string owner, string name)
{
    return juiceError(file, line, "a style cannot set `" ~ owner ~ "." ~ name
                      ~ "`: it is not a registered property, or one that is only read");
}

/// ditto
string juiceForAnother(string file, uint line, string word, string target, string type)
{
    return juiceError(file, line, "this `" ~ word ~ "` is for `" ~ target ~ "`, and it is given to `"
                      ~ type ~ "`");
}

/// ditto
string juiceStateAlone(string file, uint line, string type)
{
    return juiceError(file, line, "`" ~ type ~ "` stands directly in a style or in a template");
}

/// ditto
string juiceSharedBinding(string file, uint line, string type)
{
    return juiceError(file, line, "this `" ~ type ~ "` is one for all the controls,"
                      ~ " so nothing in it can be bound");
}

/// ditto
string juiceFixedBinding(string file, uint line, string type, string holder)
{
    return juiceError(file, line, "this `" ~ type ~ "` is in a `" ~ holder ~ "`, which stays as it is,"
                      ~ " so nothing in it can be bound");
}

/// ditto
string juiceNotWritable(string file, uint line, string path, string holder)
{
    return juiceError(file, line, "`" ~ path ~ "` cannot be written to, as a `" ~ holder
                      ~ "` stays as it is; to read it takes one `@`");
}

/// ditto
string juiceNotAPart(string file, uint line, string type)
{
    return juiceError(file, line, "a template is made of elements, and `" ~ type ~ "` is none");
}

/// ditto
string juiceNotNamed(string file, uint line, string type)
{
    return juiceError(file, line, "in a template only an element has a name, and `" ~ type
                      ~ "` is a value, one for all the controls");
}

/// ditto
string juiceMadeOnce(string file, uint line, string type)
{
    return juiceError(file, line, "`" ~ type ~ "` is an element, and one of them cannot be"
                      ~ " in all the controls; put it into the template");
}

/// ditto
string juiceWrittenOut(string file, uint line, string owner, string name, string type)
{
    return juiceError(file, line, "in a template the elements of `" ~ owner ~ "." ~ name
                      ~ "` are written out: `" ~ type ~ " { ... }`");
}

/// ditto
string juiceNotFollowed(Control, string path)(string file, uint line)
{
    static if (!__traits(hasMember, Control, firstOfPath(path)))
        return juiceNoMember(file, line, Control.stringof, firstOfPath(path));
    else static if (is(juiceTypeAt!(Control, path) == void))
        return juiceNoPath(file, line, path);
    else
        return juiceNoBindingSource(file, line, path);
}

/// The ways a value of one type becomes a value of another.
enum JuiceConversion
{
    /// It already is one, or converts to one on its own.
    identity,
    /// A string naming a member of the target enumeration.
    enumName,
    /// The target declares `static T fromJuice(R)`.
    fromJuice,
    /// The target declares a constructor taking one.
    construct,
    /// The target is Value, the framework's box, which holds anything at all.
    wrap,
    /// None of the above: the markup is asking for something impossible.
    none
}

/**
 * How a source of type R reaches a target of type T -- the whole of what this
 * markup means by conversion, in one place.
 *
 * Both channels read it and neither restates it, because two copies of a rule
 * are two rules that will eventually disagree.  It asks about *types* only,
 * which is what lets the value channel ask about a value it was handed and the
 * lexeme channel about one it folded, and both get the same answer.
 *
 * The order is from the exact to the general, and `fromJuice` deliberately
 * comes before `construct`: a type that says outright how it is built from
 * markup means it more than a constructor that merely happens to fit.
 *
 * `wrap` is last for the same reason it exists: it accepts everything, so any
 * rule that could apply instead is a better answer than it.  Nothing else
 * reaches Value today, but a `Value.fromJuice(string)` added tomorrow would
 * have to win over wrapping the string, and being last is what says so.
 */
template juiceConversion(T, R)
{
    static if (is(R : T))
        enum juiceConversion = JuiceConversion.identity;
    else static if (is(T == enum) && is(R == string))
        enum juiceConversion = JuiceConversion.enumName;
    else static if (is(typeof(T.fromJuice(R.init)) : T))
        enum juiceConversion = JuiceConversion.fromJuice;
    else static if (!is(R == string) && __traits(hasMember, T, "__ctor")
                    && is(typeof(T(R.init)) == T))
    {
        // A *declared* constructor, never the field-by-field literal D gives
        // every plain struct: `Color(0.5)` through that would be a "colour"
        // with one red field rather than a conversion anybody asked for.
        enum juiceConversion = JuiceConversion.construct;
    }
    else static if (is(T == Value) && is(typeof(Value(R.init)) == Value))
    {
        // Value is what this framework has instead of `object`, so a property
        // declared as one is saying it takes whatever the markup writes.  It
        // needs a branch of its own rather than falling into `construct`
        // above: a Value is built through `static opCall`, so it has no
        // `__ctor` for that branch to find -- and the branch cannot drop the
        // test that misses it without letting every plain struct's
        // field-by-field literal through.
        enum juiceConversion = JuiceConversion.wrap;
    }
    else
        enum juiceConversion = JuiceConversion.none;
}

/// What to say when nothing in the rule applies.
private template noConversion(T, R)
{
    enum noConversion =
        "No way to make a " ~ T.stringof ~ " out of a " ~ R.stringof
        ~ ".  A type takes conversions by declaring static " ~ T.stringof
        ~ " fromJuice(" ~ R.stringof ~ "), or a constructor taking one.";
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
 * A number is converted to the property's own numeric type first.  A property
 * takes a number of another type only where nothing can be lost, and an int
 * written in markup may well be meant for a ubyte.  What is done here is what
 * the compiler would have done in `spacing = 12`, and nothing more; a conversion
 * needing a converter -- a string into a Thickness -- is not attempted, and
 * waits for the runtime converter registry that a runtime markup loader will
 * need.
 */
void setJuiceProperty(V, Target)(Target target,
                                 immutable(RttiClassType) owner,
                                 string name,
                                 V value,
                                 string file,
                                 uint line)
{
    auto property = juiceProperty(owner, name, file, line);

    // A style or a part of a template takes it down for later.
    static if (is(Target : CherryObject))
        target.setValue(property, juiceBoxed(property, value, file, line));
    else
        target.set(property, juiceBoxed(property, value, file, line));
}

/// The attached property itself, for a binding of it.
immutable(Property) juiceProperty(immutable(RttiClassType) owner, string name,
                                  string file, uint line)
{
    auto property = PropertyRegistry.get().find(owner, name);

    if (property is null)
        throw new JUICEException(file, line,
            owner.name ~ " has no property named '" ~ name ~ "'");

    return property;
}

/// A value for a property whose type shows only at run time, as it is with an
/// attached one.
Value juiceBoxed(V)(immutable(Property) property, V value, string file, uint line)
{
    static if (__traits(isArithmetic, V) && !is(V == bool) && !is(V == enum))
        return numericValue(property.type, value, file, line);
    else
        return juiceBoxed!Value(value);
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

   /*
    * The fixtures the value channel needs, and the reason it exists: a target
    * built from something that has no spelling in the markup at all.
    */

    /// Something the generated code would have made with `new`.
    private class Cell
    {
        int n;
        this(int n) { this.n = n; }
    }

    /// The same, but default-buildable, so the markup itself can make one.
    private class Knob
    {
        int n;
    }

    /// A target reached from an object, and another reached from an array of
    /// them.  Neither converter could ever be offered a lexeme.
    private class Holder
    {
        Cell held;
        this(Cell held) { this.held = held; }

        static Holder fromJuice(Cell cell) { return new Holder(cell); }
    }

    private struct Row
    {
        Cell[] cells;

        static Row fromJuice(Cell[] cells) { return Row(cells); }
    }

    /// A struct that cannot be default-built: the rule must still be able to
    /// ask about it, because asking is a question about types.
    private struct Awkward
    {
        int n;
        @disable this();
        this(int n) { this.n = n; }
    }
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

    // One that cannot be changed any more is made in the same way.
    static assert(juiceLiteral!(immutable(Span), `"2.5"`).amount == 2.5f);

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
    // The one test in this module that reaches across to the compiler, and the
    // only reason this module names it anywhere: nothing outside a unittest
    // here calls into it.
    import cherry.core.juice.compiler : JuiceCompiler;

    static class Bucket
    {
        string title;
        float width = 0;
        Span span;
        Lean lean;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Bucket { title: "Cherry", width: 800, span: "2.5", lean: "right" }`,
                "t.juice", __LINE__));
        }
    }

    auto b = new Bucket;

    assert(b.title == "Cherry");
    assert(b.width == 800);
    assert(b.span.amount == 2.5f);
    assert(b.lean == Lean.right);
}

unittest
{
    // The rule's answer for a Value target, which is the whole of what wrap
    // adds: anything at all reaches it.
    static assert(juiceConversion!(Value, string) == JuiceConversion.wrap);
    static assert(juiceConversion!(Value, int) == JuiceConversion.wrap);
    static assert(juiceConversion!(Value, Cell) == JuiceConversion.wrap,
                  "a reference the markup built, and no converter anywhere");
    static assert(juiceConversion!(Value, Span) == JuiceConversion.wrap);

    // A Value already is one, and identity comes first -- otherwise wrapping
    // would happen twice and the second one would have to be undone.
    static assert(juiceConversion!(Value, Value) == JuiceConversion.identity);

    // Nothing else moved.  Without these the tests above would pass just as
    // well on a rule that had started answering wrap to everything.
    static assert(juiceConversion!(Span, string) == JuiceConversion.fromJuice);
    static assert(juiceConversion!(Span, float) == JuiceConversion.construct);
    static assert(juiceConversion!(Bare, int) == JuiceConversion.none);
    static assert(juiceConversion!(Lean, string) == JuiceConversion.enumName);
}

unittest
{
    // Both channels box, and neither folds: these are ordinary asserts on
    // purpose, because a Value is made when the code runs.
    auto text = juiceLiteral!(Value, `"hello"`);
    assert(text.get!string == "hello");

    auto number = juiceLiteral!(Value, `42`);
    assert(number.get!int == 42, "and it keeps the type the lexeme spelled");

    auto cell = new Cell(3);
    auto held = juiceValue!Value(cell);
    assert(held.get!Cell is cell);
}

unittest
{
    // What is filled in place and what is not.
    static class Shelf
    {
        Cell[] cells;
        void opAssign(Cell[] items) { cells = items; }
    }

    static struct Loose
    {
        Cell[] cells;
        void opAssign(Cell[] items) { cells = items; }
    }

    static assert(juiceFills!(Shelf, Cell[]));
    static assert(!juiceFills!(Shelf, string), "only what its opAssign takes");
    static assert(!juiceFills!(Loose, Cell[]), "a copy would be filled and thrown away");
    static assert(!juiceFills!(Cell[], Cell[]), "an array is simply assigned");
    static assert(!juiceFills!(Holder, Cell), "and a converter comes first");

    auto shelf = new Shelf;
    juiceFill(shelf, [new Cell(1), new Cell(2)]);
    assert(shelf.cells.length == 2 && shelf.cells[1].n == 2);
}

unittest
{
    // End to end: markup putting a nested object and a literal into properties
    // that hold anything -- the shape a content model needs, and the case that
    // failed before wrap existed.
    import cherry.core.juice.compiler : JuiceCompiler;

    static class Crate
    {
        Value content;
        Value label;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Crate { content: Knob { n: 3 }, label: "on the side" }`,
                "t.juice", __LINE__));
        }
    }

    auto crate = new Crate;

    auto knob = crate.content.get!Knob;
    assert(knob !is null && knob.n == 3, "built by the markup, boxed on the way in");
    assert(crate.label.get!string == "on the side");
}
