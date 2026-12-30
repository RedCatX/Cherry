module cherry.core.obj_test;

// This module lives outside the property/obj import cycle: the core modules
// do not import it back, so its static constructor is free to run after
// theirs.  That lets the sample control register its properties in a
// `shared static this`, exactly as a real control would.

version (unittest):

import cherry.core.obj;
import cherry.core.rtti;
import cherry.core.value;
import cherry.core.property;
import cherry.core.multicast;

import std.exception : assertThrown;

/**
 * A sample CherryObject subclass that registers its dependency properties in a
 * static constructor -- the idiomatic pattern for real controls.
 */
final class Widget : CherryObject
{
    shared static this()
    {
        PropertyMetadata widthMeta;
        widthMeta.defaultValue = Value(100);
        widthMeta.onCoerceValue = &clampNonNegative;
        widthMeta.onPropertyChanged ~= &onWidthChanged;

        widthProperty = Property.register("width", getRtti!int(), getRtti!Widget(), widthMeta);

        // A coerce callback that returns the wrong type, so that the check on
        // its result has something to catch.
        PropertyMetadata strayMeta;
        strayMeta.defaultValue = Value(0);
        strayMeta.onCoerceValue = &coerceToText;
        strayProperty = Property.register("stray", getRtti!int(), getRtti!Widget(), strayMeta);
        titleProperty = Property.register("title", getRtti!string(), getRtti!Widget());
        evenProperty  = Property.register("even", getRtti!int(), getRtti!Widget(),
                                          PropertyMetadata.init, &isEven);
    }

    static immutable(Property) widthProperty;
    static immutable(Property) titleProperty;
    static immutable(Property) evenProperty;
    static immutable(Property) strayProperty;
}

/**
 * A subclass that watches the protected hook, so that it can be pinned down
 * when it fires and where it sits relative to the metadata handlers.
 */
final class Watched : CherryObject
{
    shared static this()
    {
        PropertyMetadata meta;
        meta.defaultValue = Value(0);
        meta.onPropertyChanged ~= &recordHandler;

        markProperty = Property.register("mark", getRtti!int(), getRtti!Watched(), meta);
    }

    static immutable(Property) markProperty;

protected:
    override void propertyChangedInternal(immutable(Property) property,
                                          ref immutable(PropertyMetadata) metadata,
                                          const(Value) oldValue,
                                          const(Value) newValue)
    {
        changeLog ~= "hook";
        hookOld = Value(oldValue);
        hookNew = Value(newValue);
        hookPropertyName = property.name;
    }
}

private string[] changeLog;
private Value hookOld;
private Value hookNew;
private string hookPropertyName;

private void recordHandler(const(Object), const(Value), const(Value))
{
    changeLog ~= "handler";
}

private int widthChangedCount;

private Value clampNonNegative(Object, Value v)
{
    return v.get!int < 0 ? Value(0) : v;
}

private Value coerceToText(Object, Value)
{
    return Value("not a number");
}

private bool isEven(const(Value) v)
{
    return (v.get!int & 1) == 0;
}

private Value lastOldWidth;
private Value lastNewWidth;

private void onWidthChanged(const(Object), const(Value) oldValue, const(Value) newValue)
{
    widthChangedCount++;
    lastOldWidth = Value(oldValue);
    lastNewWidth = Value(newValue);
}

unittest
{
    auto w = new Widget;

    // An unset property returns its default.
    assert(w.getValue(Widget.widthProperty).get!int == 100);
    assert(!w.hasLocalValue(Widget.widthProperty));

    // Setting a value stores it and fires the change handler once.
    widthChangedCount = 0;
    w.setValue(Widget.widthProperty, Value(250));
    assert(w.getValue(Widget.widthProperty).get!int == 250);
    assert(w.hasLocalValue(Widget.widthProperty));
    assert(widthChangedCount == 1);

    // Setting the same effective value again does not fire the handler.
    w.setValue(Widget.widthProperty, Value(250));
    assert(widthChangedCount == 1);

    // Coercion clamps a negative width to zero.
    w.setValue(Widget.widthProperty, Value(-5));
    assert(w.getValue(Widget.widthProperty).get!int == 0);

    // clearValue reverts to the default.
    w.clearValue(Widget.widthProperty);
    assert(w.getValue(Widget.widthProperty).get!int == 100);
    assert(!w.hasLocalValue(Widget.widthProperty));

    // A type mismatch is rejected.
    assertThrown(w.setValue(Widget.titleProperty, Value(42)));

    // The validator rejects odd numbers but accepts even ones.
    assertThrown(w.setValue(Widget.evenProperty, Value(3)));
    w.setValue(Widget.evenProperty, Value(4));
    assert(w.getValue(Widget.evenProperty).get!int == 4);

    // Separate instances keep independent stores.
    auto w2 = new Widget;
    w.setValue(Widget.widthProperty, Value(10));
    assert(w2.getValue(Widget.widthProperty).get!int == 100);
}

unittest
{
    // Clearing a value is a change like any other, and is reported like one.
    //
    // It used to be silent, which made it the one way to move a property
    // without anyone hearing: a control that reverts its Width to the default
    // would have gone on being laid out at the width it no longer has.
    auto w = new Widget;

    w.setValue(Widget.widthProperty, Value(250));
    widthChangedCount = 0;

    w.clearValue(Widget.widthProperty);
    assert(widthChangedCount == 1);
    assert(lastOldWidth.get!int == 250);
    assert(lastNewWidth.get!int == 100, "the default is what it reverted to");

    // Nothing was set, so nothing changed and nobody is told.
    w.clearValue(Widget.widthProperty);
    assert(widthChangedCount == 1);

    // Set to what the default already is: the store changes, the effective
    // value does not, and the handlers hear about neither the set nor the
    // clear.
    w.setValue(Widget.widthProperty, Value(100));
    assert(widthChangedCount == 1);
    assert(w.hasLocalValue(Widget.widthProperty));

    w.clearValue(Widget.widthProperty);
    assert(widthChangedCount == 1);
    assert(!w.hasLocalValue(Widget.widthProperty));
}

unittest
{
    // The hook a layer above the property system hangs its own bookkeeping on.
    auto w = new Watched;
    changeLog = null;

    w.setValue(Watched.markProperty, Value(7));

    assert(changeLog == ["hook", "handler"],
           "the framework settles its invariants before any handler looks");
    assert(hookPropertyName == "mark");
    assert(hookOld.get!int == 0 && hookNew.get!int == 7);

    // Only an effective change reaches it, on the same terms as the handlers.
    changeLog = null;
    w.setValue(Watched.markProperty, Value(7));
    assert(changeLog == []);

    // Including the change a clearValue makes.
    changeLog = null;
    w.clearValue(Watched.markProperty);
    assert(changeLog == ["hook", "handler"]);
    assert(hookOld.get!int == 7 && hookNew.get!int == 0);
}

unittest
{
    // A coerce callback is held to the same rule as the caller.  Without the
    // check its result would go straight into the store, and the mistake would
    // only be heard about at the next read of the property -- by which point
    // nothing points back at the coercion.
    auto w = new Widget;

    assertThrown(w.setValue(Widget.strayProperty, Value(1)));

    assert(!w.hasLocalValue(Widget.strayProperty), "and nothing was stored");
    assert(w.getValue(Widget.strayProperty).get!int == 0);
}

unittest
{
    // The per-instance event: the only one of the three notifications an
    // outsider can use, and the one a binding is built on.
    auto one = new Widget;
    auto two = new Widget;

    immutable(Property)[] seen;
    Value[] news;

    one.onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                              const(Value) oldValue, const(Value) newValue)
    {
        assert(sender is one, "the sender is the object subscribed to");
        seen ~= property;
        news ~= Value(newValue);
    };

    one.setValue(Widget.widthProperty, Value(42));
    assert(seen.length == 1 && seen[0] is Widget.widthProperty);
    assert(news[0].get!int == 42);

    // Another instance of the same type is another object: unlike the
    // metadata's handler list, this does not hear about it.
    two.setValue(Widget.widthProperty, Value(7));
    assert(seen.length == 1);

    // A different property of the same object does reach the subscriber, which
    // is why the property is handed over -- the filtering is the subscriber's.
    one.setValue(Widget.titleProperty, Value("hello"));
    assert(seen.length == 2 && seen[1] is Widget.titleProperty);

    // Only an effective change, on the same terms as the other two.
    one.setValue(Widget.titleProperty, Value("hello"));
    assert(seen.length == 2);

    // And clearing is a change like any other.
    one.clearValue(Widget.widthProperty);
    assert(seen.length == 3 && seen[2] is Widget.widthProperty);
    assert(news[2].get!int == 100, "the default it reverted to");
}

unittest
{
    // Unsubscribing stops it, which is what lets a binding detach.
    auto w = new Widget;
    int heard;

    void handler(CherryObject, immutable(Property), const(Value), const(Value))
    {
        ++heard;
    }

    w.onPropertyChanged ~= &handler;
    w.setValue(Widget.widthProperty, Value(1));
    assert(heard == 1);

    w.onPropertyChanged -= &handler;
    w.setValue(Widget.widthProperty, Value(2));
    assert(heard == 1);
}

/**
 * A property declared as Value, which is how a property says it holds
 * anything -- the shape ContentControl.content will take.
 */
final class Box : CherryObject
{
    shared static this()
    {
        anythingProperty = Property.register("anything", getRtti!Value(),
                                             getRtti!Box());

        PropertyMetadata countMeta;
        countMeta.defaultValue = Value(0);
        countProperty = Property.register("count", getRtti!int(),
                                          getRtti!Box(), countMeta);
    }

    static immutable(Property) anythingProperty;
    static immutable(Property) countProperty;
}

private class Lump { int n; this(int n) { this.n = n; } }

unittest
{
    // Anything at all goes into it, and comes back as what went in.
    auto box = new Box;

    box.setValue(Box.anythingProperty, Value(42));
    assert(box.getValue(Box.anythingProperty).get!int == 42);

    box.setValue(Box.anythingProperty, Value("text"));
    assert(box.getValue(Box.anythingProperty).get!string == "text");

    auto lump = new Lump(7);
    box.setValue(Box.anythingProperty, Value(lump));
    assert(box.getValue(Box.anythingProperty).get!Lump is lump,
           "a reference the property system has never heard of");
}

unittest
{
    // The absence of a value still fits, which is a separate clause and would
    // be easy to break while widening the one next to it.
    auto box = new Box;

    box.setValue(Box.anythingProperty, Value.init);
    assert(box.getValue(Box.anythingProperty).empty);
}

unittest
{
    // And every other declared type is checked exactly as before -- without
    // this the tests above would pass on a property system that had stopped
    // checking anything.
    auto box = new Box;

    assertThrown(box.setValue(Box.countProperty, Value("not a number")));
    assertThrown(box.setValue(Box.countProperty, Value(new Lump(1))));

    box.setValue(Box.countProperty, Value(3));
    assert(box.getValue(Box.countProperty).get!int == 3);
}

/**
 * An object with somebody to inherit from, which plain CherryObjects have not.
 */
final class Leaf : CherryObject
{
    shared static this()
    {
        PropertyMetadata toneMeta;
        toneMeta.defaultValue = Value(0);
        toneMeta.inherits = true;
        toneProperty = Property.register("tone", getRtti!int(), getRtti!Leaf(), toneMeta);
    }

    static immutable(Property) toneProperty;

    this(Leaf above = null)
    {
        hangUnder(above);
    }

    @property int tone() const
    {
        return getValue(toneProperty).get!int;
    }

    /// Moves the leaf, and what hangs under it, from one place to another.
    void hangUnder(Leaf above)
    {
        import std.algorithm.mutation : remove;

        auto former = _above;

        if (former !is null)
            former._below = former._below.dup.remove!(leaf => leaf is this);

        _above = above;

        if (above !is null)
            above._below = above._below ~ this;

        inheritanceParentChanged(former);
    }

    /// Writes down every change of the tone it hears about.
    void listen()
    {
        onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                              const(Value) oldValue, const(Value) newValue) {
            assert(sender is this && property is toneProperty);
            heard ~= [oldValue.get!int, newValue.get!int];

            if (meanwhile !is null)
                meanwhile();
        };
    }

    int[2][] heard;

    /// What else happens when it hears of one.
    void delegate() meanwhile;

protected:
    override @property const(CherryObject) inheritanceParent() const
    {
        return _above;
    }

    override void eachInheritanceChild(scope void delegate(CherryObject child) visit)
    {
        foreach (leaf; _below)
            visit(leaf);
    }

private:
    Leaf   _above;
    Leaf[] _below;
}

unittest
{
    // The strongest origin is in effect, whatever order they arrive in, and
    // taking one away uncovers the next.
    auto w = new Widget;
    auto width = Widget.widthProperty;

    int effective() { return w.getValue(width).get!int; }

    assert(effective == 100 && w.valueOrigin(width) == ValueOrigin.default_);

    w.setValue(width, ValueOrigin.style, Value(2));
    w.setValue(width, ValueOrigin.animation, Value(5));
    w.setValue(width, ValueOrigin.theme, Value(1));
    w.setValue(width, ValueOrigin.local, Value(4));
    w.setValue(width, ValueOrigin.template_, Value(3));

    foreach_reverse (expected; 1 .. 6)
    {
        immutable origin = cast(ValueOrigin)(ValueOrigin.theme + expected - 1);

        assert(effective == expected && w.valueOrigin(width) == origin);
        w.clearValue(width, origin);
    }

    assert(effective == 100 && w.valueOrigin(width) == ValueOrigin.default_);

    // Other properties of the same object have layers of their own.
    auto even = Widget.evenProperty;
    w.setValue(even, ValueOrigin.style, Value(8));
    w.setValue(width, ValueOrigin.style, Value(9));
    w.clearValue(width, ValueOrigin.style);
    assert(w.getValue(even).get!int == 8 && effective == 100);
}

unittest
{
    // A style does not touch what the program assigned, and is there again when
    // the program takes its value back.
    auto w = new Widget;
    auto width = Widget.widthProperty;

    w.setValue(width, ValueOrigin.style, Value(20));
    assert(!w.hasLocalValue(width), "nobody assigned anything");

    w.setValue(width, Value(30));
    assert(w.hasLocalValue(width));

    // Covered, so nobody hears about it -- until it is uncovered.
    widthChangedCount = 0;
    w.setValue(width, ValueOrigin.style, Value(21));
    assert(widthChangedCount == 0 && w.getValue(width).get!int == 30);

    w.clearValue(width);
    assert(widthChangedCount == 1);
    assert(lastOldWidth.get!int == 30 && lastNewWidth.get!int == 21);

    // In effect, so a change to it is a change of the property.
    w.setValue(width, ValueOrigin.style, Value(22));
    assert(widthChangedCount == 2 && lastNewWidth.get!int == 22);

    w.clearValue(width, ValueOrigin.style);
    assert(widthChangedCount == 3 && lastNewWidth.get!int == 100);

    // There is nothing left to take away.
    w.clearValue(width, ValueOrigin.style);
    assert(widthChangedCount == 3);
}

unittest
{
    // Every origin is held to the rules an assignment is held to.
    auto w = new Widget;

    assertThrown(w.setValue(Widget.titleProperty, ValueOrigin.style, Value(42)));
    assertThrown(w.setValue(Widget.evenProperty, ValueOrigin.style, Value(3)));
    assert(w.valueOrigin(Widget.titleProperty) == ValueOrigin.default_, "and nothing was stored");
    assert(w.valueOrigin(Widget.evenProperty) == ValueOrigin.default_);

    w.setValue(Widget.widthProperty, ValueOrigin.style, Value(-5));
    assert(w.getValue(Widget.widthProperty).get!int == 0, "coerced");
}

unittest
{
    // What a style gives an ancestor is inherited like what is assigned to it.
    auto top = new Leaf;
    auto middle = new Leaf(top);
    auto bottom = new Leaf(middle);

    assert(bottom.tone == 0 && bottom.valueOrigin(Leaf.toneProperty) == ValueOrigin.default_);

    top.setValue(Leaf.toneProperty, ValueOrigin.theme, Value(1));
    assert(bottom.tone == 1 && bottom.valueOrigin(Leaf.toneProperty) == ValueOrigin.inherited);

    // The nearest one, and any value of one's own is nearer than that.
    middle.setValue(Leaf.toneProperty, Value(2));
    assert(bottom.tone == 2);

    bottom.setValue(Leaf.toneProperty, ValueOrigin.theme, Value(3));
    assert(bottom.tone == 3 && bottom.valueOrigin(Leaf.toneProperty) == ValueOrigin.theme);
}

unittest
{
    // A change is heard by everyone whose value it changes, however far below,
    // and by nobody else.
    auto top = new Leaf;
    auto middle = new Leaf(top);
    auto bottom = new Leaf(middle);
    auto aside = new Leaf(top);
    aside.setValue(Leaf.toneProperty, Value(9));
    auto underAside = new Leaf(aside);

    foreach (leaf; [top, middle, bottom, aside, underAside])
        leaf.listen();

    top.setValue(Leaf.toneProperty, Value(1));
    assert(top.heard == [[0, 1]] && middle.heard == [[0, 1]] && bottom.heard == [[0, 1]]);
    assert(aside.heard is null && underAside.heard is null, "covered by a value of its own");

    // The same value put in between changes nothing for anybody.
    middle.setValue(Leaf.toneProperty, Value(1));
    assert(middle.heard.length == 1 && bottom.heard.length == 1);

    // And then covers what comes from above, until it is taken away.
    top.setValue(Leaf.toneProperty, Value(2));
    assert(top.heard.length == 2 && middle.heard.length == 1 && bottom.heard.length == 1);

    middle.clearValue(Leaf.toneProperty);
    assert(middle.heard[1] == [1, 2] && bottom.heard[1] == [1, 2]);

    top.clearValue(Leaf.toneProperty);
    assert(bottom.heard[2] == [2, 0], "back to the default");

    // What a style gives travels the same way.
    top.setValue(Leaf.toneProperty, ValueOrigin.style, Value(5));
    assert(bottom.heard[3] == [0, 5]);

    // Covered by an assigned value where it is, it is covered below as well.
    top.setValue(Leaf.toneProperty, Value(6));
    top.setValue(Leaf.toneProperty, ValueOrigin.style, Value(7));
    assert(bottom.heard.length == 5 && bottom.heard[4] == [5, 6]);
}

unittest
{
    // Going from one place in a tree to another changes what is inherited, and
    // everyone who goes along is told once.
    auto warm = new Leaf;
    auto cold = new Leaf;
    warm.setValue(Leaf.toneProperty, Value(1));
    cold.setValue(Leaf.toneProperty, Value(2));

    auto branch = new Leaf;
    auto twig = new Leaf(branch);
    branch.listen();
    twig.listen();

    branch.hangUnder(warm);
    assert(branch.heard == [[0, 1]] && twig.heard == [[0, 1]]);

    branch.hangUnder(cold);
    assert(branch.heard[1] == [1, 2] && twig.heard[1] == [1, 2]);

    branch.hangUnder(null);
    assert(branch.heard[2] == [2, 0] && twig.heard[2] == [2, 0]);

    // To a place that gives the same as the last one: nothing to tell.
    branch.hangUnder(new Leaf);
    assert(branch.heard.length == 3 && twig.heard.length == 3);
}

unittest
{
    // A handler may do anything, and still the last thing everybody hears is
    // the value they have.
    auto top = new Leaf;
    auto first = new Leaf(top);
    auto second = new Leaf(top);
    auto under = new Leaf(first);

    foreach (leaf; [first, second, under])
        leaf.listen();

    // Changing the value again, from inside the news of it.
    first.meanwhile = () { first.meanwhile = null; top.setValue(Leaf.toneProperty, Value(2)); };
    top.setValue(Leaf.toneProperty, Value(1));

    foreach (leaf; [first, second, under])
        assert(leaf.tone == 2 && leaf.heard[$ - 1][1] == 2);

    // Taking a value of one's own: the news stops there, and those below hear
    // of that value instead.
    first.meanwhile = () { first.meanwhile = null; first.setValue(Leaf.toneProperty, Value(8)); };
    top.setValue(Leaf.toneProperty, Value(3));
    assert(under.tone == 8 && under.heard[$ - 1][1] == 8);
    assert(second.heard[$ - 1] == [2, 3]);

    // Taking out one whose turn has not come.
    first.clearValue(Leaf.toneProperty);
    first.meanwhile = () { first.meanwhile = null; second.hangUnder(null); };
    top.setValue(Leaf.toneProperty, Value(4));
    assert(second.tone == 0 && second.heard[$ - 1][1] == 0);
}

unittest
{
    // A read-only property cannot be taken back from outside either: clearing
    // it would be a way to write its default over what the owner has said.
    static class Gauge : CherryObject
    {
        static immutable(ReadOnlyPropertyKey) levelKey;

        shared static this()
        {
            PropertyMetadata meta;
            meta.defaultValue = Value(0);
            levelKey = Property.registerReadOnly("level", getRtti!int(), getRtti!Gauge(), meta);
        }
    }

    auto gauge = new Gauge;
    gauge.setValue(Gauge.levelKey, Value(7));

    assertThrown!Exception(gauge.clearValue(Gauge.levelKey.property));
    assert(gauge.getValue(Gauge.levelKey.property) == Value(7));

    // Nor is it anything the user could change.
    assertThrown!Exception(gauge.offerValue(Gauge.levelKey.property, Value(8)));
}

/**
 * A number held between two others, which can change as well.
 */
final class Between : CherryObject
{
    shared static this()
    {
        PropertyMetadata lowMeta;
        lowMeta.defaultValue = Value(0);
        lowMeta.onPropertyChanged ~= &limitChanged;
        lowProperty = Property.register("low", getRtti!int(), getRtti!Between(), lowMeta);

        PropertyMetadata highMeta;
        highMeta.defaultValue = Value(10);
        highMeta.onPropertyChanged ~= &limitChanged;
        highProperty = Property.register("high", getRtti!int(), getRtti!Between(), highMeta);

        PropertyMetadata numberMeta;
        numberMeta.defaultValue = Value(3);
        numberMeta.onCoerceValue = &withinLimits;
        numberProperty = Property.register("number", getRtti!int(), getRtti!Between(), numberMeta);
    }

    static immutable(Property) lowProperty;
    static immutable(Property) highProperty;
    static immutable(Property) numberProperty;

    @property int number() const { return getValue(numberProperty).get!int; }

    void limits(int low, int high)
    {
        setValue(lowProperty, Value(low));
        setValue(highProperty, Value(high));
    }

private:
    static Value withinLimits(Object obj, Value value)
    {
        auto self = cast(Between) obj;
        immutable low = self.getValue(lowProperty).get!int;
        immutable high = self.getValue(highProperty).get!int;
        immutable number = value.get!int;

        return Value(number < low ? low : number > high ? high : number);
    }

    static void limitChanged(const(Object) obj, const(Value), const(Value))
    {
        (cast(Between) cast() obj).coerceValue(numberProperty);
    }
}

unittest
{
    // A value that did not fit comes back when there is room for it, whichever was
    // assigned first.
    auto b = new Between;
    int[2][] heard;
    b.onPropertyChanged ~= (CherryObject, immutable(Property) property, const(Value) was, const(Value) now) {
        if (property is Between.numberProperty)
            heard ~= [was.get!int, now.get!int];
    };

    b.setValue(Between.numberProperty, Value(50));
    assert(b.number == 10 && heard == [[3, 10]]);

    b.setValue(Between.highProperty, Value(40));
    assert(b.number == 40 && heard == [[3, 10], [10, 40]]);

    b.setValue(Between.highProperty, Value(100));
    assert(b.number == 50);

    // With nothing in its way it changes with none of them any more.
    heard = null;
    b.setValue(Between.highProperty, Value(200));
    assert(b.number == 50 && heard.length == 0);

    // The last one given counts, and not one from before.
    b.setValue(Between.numberProperty, Value(5));
    b.setValue(Between.highProperty, Value(4));
    b.setValue(Between.numberProperty, Value(2));
    b.setValue(Between.highProperty, Value(100));
    assert(b.number == 2);

    // And one that was taken back does not count at all.
    b.setValue(Between.numberProperty, Value(500));
    b.clearValue(Between.numberProperty);
    b.setValue(Between.highProperty, Value(1000));
    assert(b.number == 3 && !b.hasLocalValue(Between.numberProperty));
}

unittest
{
    // The default is held to the limits as well, and stays the default.
    auto b = new Between;

    b.limits(5, 10);
    assert(b.number == 5);
    assert(b.valueOrigin(Between.numberProperty) == ValueOrigin.default_);
    assert(!b.hasLocalValue(Between.numberProperty));

    b.setValue(Between.numberProperty, Value(7));
    assert(b.number == 7);
    b.setValue(Between.lowProperty, Value(6));
    b.clearValue(Between.numberProperty);
    assert(b.number == 6);

    b.limits(0, 10);
    assert(b.number == 3);
}

unittest
{
    // Each origin keeps what it gave, and only the one in effect is heard of.
    auto b = new Between;
    int told;
    b.onPropertyChanged ~= (CherryObject, immutable(Property) property, const(Value), const(Value)) {
        if (property is Between.numberProperty)
            ++told;
    };

    b.setValue(Between.numberProperty, ValueOrigin.theme, Value(20));
    b.setValue(Between.numberProperty, ValueOrigin.template_, Value(30));
    b.setValue(Between.numberProperty, Value(40));
    assert(b.number == 10);

    told = 0;
    b.setValue(Between.highProperty, Value(100));
    assert(b.number == 40 && told == 1);

    b.clearValue(Between.numberProperty);
    assert(b.number == 30);
    b.setValue(Between.highProperty, Value(25));
    assert(b.number == 25);
    b.clearValue(Between.numberProperty, ValueOrigin.template_);
    assert(b.number == 20);
}

unittest
{
    // A value that a template works out is not for the user to change, and it stays one
    // of those when it is coerced anew.
    auto b = new Between;
    b.setValue(Between.numberProperty, ValueOrigin.template_, Value(20), true);
    b.offerValue(Between.numberProperty, Value(5));
    assert(b.number == 10);

    b.setValue(Between.highProperty, Value(100));
    b.offerValue(Between.numberProperty, Value(5));
    assert(b.number == 20 && !b.hasLocalValue(Between.numberProperty));

    // Until the template says something that is the same for all.
    b.setValue(Between.numberProperty, ValueOrigin.template_, Value(20));
    b.offerValue(Between.numberProperty, Value(5));
    assert(b.number == 5);
}
