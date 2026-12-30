module cherry.core.juice.binding_test;

/*
 * Bindings written in markup, exercised the way an application writes them.
 *
 * **A module apart from compiler_test.d, and not by accident.** That one proves
 * something these cannot: it imports the compiler and nothing else, so the code
 * the preamble generates is shown to bring in everything it needs.  A binding
 * test has to build a source and a target, which means naming the property
 * system -- so it is kept here, where those imports say nothing misleading.
 *
 * Both live outside compiler.d for the same reason: a compile-time call into a
 * module that is itself still being analysed reaches paths the compiler has not
 * finished with, and DMD gives up on an ordinary array append.
 */

import cherry.core.binding;
import cherry.core.juice.compiler;
import cherry.core.obj;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;

version (unittest)
{
   /// A plain model: no base class, one event per property.
    private class Model
    {
        mixin Bindable!(string, "caption",
                        int,    "left",
                        int,    "right",
                        Model,  "next");

        Model plain;
    }

   /// A framework object to bind into, and sometimes out of.
    private class Panel : CherryObject
    {
        shared static this()
        {
            PropertyMetadata textMeta;
            textMeta.defaultValue = Value("");
            titleProperty = Property.register("title", getRtti!string(),
                                              getRtti!Panel(), textMeta);

            PropertyMetadata sizeMeta;
            sizeMeta.defaultValue = Value(0);
            sizeProperty = Property.register("size", getRtti!int(),
                                             getRtti!Panel(), sizeMeta);

            PropertyMetadata extentMeta;
            extentMeta.defaultValue = Value(Extent());
            extentProperty = Property.register("extent", getRtti!Extent(),
                                               getRtti!Panel(), extentMeta);

            slotProperty = Property.registerAttached("slot", getRtti!int(),
                                                     getRtti!Panel(), sizeMeta);
        }

        static immutable(Property) titleProperty;
        static immutable(Property) sizeProperty;
        static immutable(Property) extentProperty;
        static immutable(Property) slotProperty;

        @property string title() const { return getValue(titleProperty).get!string; }
        @property void title(string v) { setValue(titleProperty, Value(v)); }

        @property int size() const { return getValue(sizeProperty).get!int; }
        @property void size(int v) { setValue(sizeProperty, Value(v)); }

        @property Extent extent() const { return getValue(extentProperty).get!Extent; }
        @property void extent(Extent v) { setValue(extentProperty, Value(v)); }
    }

    private struct Extent
    {
        int wide;
        int high;
    }
}

unittest
{
    // One-way from a plain model.  The path in the markup becomes a typed read
    // in the generated code, so `person.caption` is checked by the D compiler.
    static class View : Panel
    {
        Model person;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View { title: @person.caption }`, "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    model.caption = "first";

    auto view = new View(model);
    assert(view.title == "first", "read once as the binding went on");

    model.caption = "second";
    assert(view.title == "second");
}

unittest
{
    // Two-way: the target's writes reach the model, and do not bounce back.
    static class View : Panel
    {
        Model person;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View { title: @@person.caption }`, "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    auto view = new View(model);

    model.caption = "from the model";
    assert(view.title == "from the model");

    view.title = "from the view";
    assert(model.caption == "from the view");
}

unittest
{
    // One framework object driving another: the same markup, a different kind
    // of source, and the compiler picks between them.
    static class View : Panel
    {
        Panel other;

        this(Panel source)
        {
            other = source;
            mixin(JuiceCompiler.loadFromText(
                `View { title: @other.title }`, "t.juice", __LINE__));
        }
    }

    auto source = new Panel;
    source.title = "before";

    auto view = new View(source);
    assert(view.title == "before");

    source.title = "after";
    assert(view.title == "after");
}

unittest
{
    // An expression over two sources: either moving recomputes the whole thing,
    // and the expression itself is compiled by D rather than interpreted.
    static class View : Panel
    {
        Model person;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View { size: @{ person.left + person.right * 2 } }`,
                "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    model.left = 1;
    model.right = 2;

    auto view = new View(model);
    assert(view.size == 5, "one plus two twos -- D's own precedence");

    model.left = 10;
    assert(view.size == 14);

    model.right = 0;
    assert(view.size == 10);
}

unittest
{
    // A constant in an expression is not a source.  Enum.member sits in the
    // token stream exactly as a path does, and only the generated code can tell
    // them apart -- so it must compile, and must not be listened to.
    static class View : Panel
    {
        Model person;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View { size: @{ person.left + Sizes.step } }`, "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    model.left = 5;

    auto view = new View(model);
    assert(view.size == 105);

    model.left = 6;
    assert(view.size == 106, "the path is still watched");
}

version (unittest) private enum Sizes { step = 100 }

unittest
{
    // What the markup refuses, and refuses while compiling.
    static class View : Panel
    {
        Model person;
        int   plain;

        this(Model model) { person = model; }

        // Templated, so the body is analysed only when asked about.  A plain
        // method carrying a failing static assert would fire it while the class
        // itself is being read, before any trait could catch it.

        // A target that is not a registered property has nothing to bind.
        void badTarget()()
        {
            mixin(JuiceCompiler.loadFromText(
                `View { plain: @person.left }`, "t.juice", __LINE__));
        }

        // A source that announces nothing can be read but never followed.
        void badSource()()
        {
            mixin(JuiceCompiler.loadFromText(
                `View { size: @person.missing }`, "t.juice", __LINE__));
        }

        // The path is there and leads to something nobody hears of.
        void silentSource()()
        {
            mixin(JuiceCompiler.loadFromText(
                `View { size: @person.plain.next.plain }`, "t.juice", __LINE__));
        }

        // Neither does one that begins with nothing at all.
        void noSource()()
        {
            mixin(JuiceCompiler.loadFromText(
                `View { size: @{ persn.left + 1 } }`, "t.juice", __LINE__));
        }

        // An expression of constants never changes.
        void constant()()
        {
            mixin(JuiceCompiler.loadFromText(
                `View { size: @{ Sizes.step + 1 } }`, "t.juice", __LINE__));
        }

        // And one that is fine, so the refusals above are shown to be about
        // what they claim and not about the shape of the test.
        void good()()
        {
            mixin(JuiceCompiler.loadFromText(
                `View { size: @person.left }`, "t.juice", __LINE__));
        }
    }

    auto view = new View(new Model);

    static assert(!__traits(compiles, view.badTarget()),
                  "binding into a plain field must not compile");
    static assert(!__traits(compiles, view.badSource()),
                  "binding to a name the model does not have must not compile");
    static assert(!__traits(compiles, view.silentSource()));
    static assert(!__traits(compiles, view.noSource()));
    static assert(!__traits(compiles, view.constant()));
    static assert(__traits(compiles, view.good()),
                  "and a well-formed one still does");
}

unittest
{
    // A path is followed link by link, wherever it leads at the moment.  The
    // first object may be a field nobody else can see.
    static class View : Panel
    {
        private Model person;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View {
                     title: @person.next.next.caption,
                     size: @{ person.next.left + 1 }
                 }`, "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    auto view = new View(model);
    assert(view.title == "" && view.size == 0, "there is no way there yet");

    auto near = new Model;
    near.left = 1;
    model.next = near;
    assert(view.title == "" && view.size == 2);

    near.next = new Model;
    near.next.caption = "far";
    assert(view.title == "far");

    auto other = new Model;
    other.next = new Model;
    other.next.caption = "elsewhere";
    other.left = 10;
    model.next = other;
    assert(view.title == "elsewhere" && view.size == 11);

    near.next.caption = "nobody is listening";
    near.left = 100;
    assert(view.title == "elsewhere" && view.size == 11);

    model.next = null;
    assert(view.title == "" && view.size == 0);
}

unittest
{
    // Two-way along a path: what is assigned goes to the object that is at the
    // end of it now.
    static class View : Panel
    {
        Model person;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View { title: @@person.next.caption }`, "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    auto view = new View(model);

    view.title = "nowhere to go";
    assert(view.title == "");

    model.next = new Model;
    view.title = "typed in";
    assert(model.next.caption == "typed in" && view.title == "typed in");
}

unittest
{
    // A path that starts with a property of the object itself, and one that ends
    // inside of a value.
    static class View : Panel
    {
        Panel other;

        this(Panel source)
        {
            other = source;
            mixin(JuiceCompiler.loadFromText(
                `View { title: @{ size > 5 ? "big" : "small" }, size: @other.extent.wide }`,
                "t.juice", __LINE__));
        }
    }

    auto source = new Panel;
    auto view = new View(source);
    assert(view.title == "small");

    source.extent = Extent(7, 1);
    assert(view.size == 7 && view.title == "big");
}

unittest
{
    // An attached property can be bound like any other.
    static class View : Panel
    {
        Model person;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View { Panel.slot: @person.left }`, "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    auto view = new View(model);

    model.left = 3;
    assert(view.getValue(Panel.slotProperty).get!int == 3);
}

unittest
{
    // What a binding brings is made into what the property holds, by the rule for
    // everything else in markup.
    static class View : Panel
    {
        Model person;
        Panel other;
        long  far;

        this(Model model)
        {
            person = model;
            mixin(JuiceCompiler.loadFromText(
                `View {
                     title: @{ person.left > 1 ? "many" : "few" },
                     size: @{ person.left + far },
                     Panel.slot: @{ person.left * 0.5 }
                 }`, "t.juice", __LINE__));
        }

        void wrong()()
        {
            mixin(JuiceCompiler.loadFromText(`{ size: @person.caption }`, "t.juice", __LINE__));
        }
    }

    auto model = new Model;
    model.left = 8;
    auto view = new View(model);

    assert(view.title == "many" && view.size == 8);
    assert(view.getValue(Panel.slotProperty).get!int == 4);

    model.left = 1;
    assert(view.title == "few" && view.size == 1);

    static assert(!__traits(compiles, view.wrong()));
}
