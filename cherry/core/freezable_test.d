module cherry.core.freezable_test;

// Outside of obj.d for the reason obj_test.d gives: the classes used here register
// their properties in module constructors.

version (unittest):

import core.thread : Thread;

import std.exception : assertThrown, collectExceptionMsg;

import cherry.core.binding;
import cherry.core.obj;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.threading : DispatcherObject;
import cherry.core.value;

private:

/// Something plain that can be frozen.
class Ink : Freezable
{
    shared static this()
    {
        PropertyMetadata shadeMeta;
        shadeMeta.defaultValue = Value(1);
        shadeMeta.onCoerceValue = (Object, Value value) => Value(value.get!int > 100 ? 100 : value.get!int);
        shadeProperty = Property.register("shade", getRtti!int(), getRtti!Ink(), shadeMeta);

        PropertyMetadata usedMeta;
        usedMeta.defaultValue = Value(0);
        usedKey = Property.registerReadOnly("used", getRtti!int(), getRtti!Ink(), usedMeta);
    }

    static immutable(Property) shadeProperty;
    static immutable(ReadOnlyPropertyKey) usedKey;

    this(int shade = 1) { this.shade = shade; }

    @property int shade() const { return getValue(shadeProperty).get!int; }
    @property void shade(int value) { setValue(shadeProperty, Value(value)); }

    void coerce() { coerceValue(shadeProperty); }
}

/// Something made of other objects.
class Nib : Freezable
{
    shared static this()
    {
        PropertyMetadata inkMeta;
        inkMeta.defaultValue = Value(cast(Ink) null);
        inkProperty = Property.register("ink", getRtti!Ink(), getRtti!Nib(), inkMeta);

        PropertyMetadata restMeta;
        restMeta.defaultValue = Value(cast(CherryObject) null);
        restProperty = Property.register("rest", getRtti!CherryObject(), getRtti!Nib(), restMeta);
    }

    static immutable(Property) inkProperty;
    static immutable(Property) restProperty;

    @property Ink ink() const { return getValue(inkProperty).get!Ink; }
    @property void ink(Ink value) { setValue(inkProperty, Value(value)); }

    @property CherryObject rest() const { return getValue(restProperty).get!CherryObject; }
    @property void rest(CherryObject value) { setValue(restProperty, Value(value)); }
}

/// And one that keeps some of them outside of its properties.
class Box : Nib
{
    Ink[] spare;

    protected override void eachPart(scope void delegate(DispatcherObject part) visit)
    {
        super.eachPart(visit);

        foreach (ink; spare)
            visit(ink);
    }
}

/// An object that cannot be frozen.
class Hand : CherryObject
{
}

/// Runs something on another thread, and says what it threw, if anything.
string elsewhere(void delegate() work)
{
    string message;

    auto thread = new Thread({ message = collectExceptionMsg(work()); });
    thread.start();
    thread.join();

    return message;
}

unittest
{
    // Until then it is an object like any other, and from then on there is no way to
    // change it.
    auto ink = new Ink(5);
    ink.shade = 7;
    assert(!ink.isFrozen);

    ink.freeze();
    assert(ink.isFrozen);

    assert(collectExceptionMsg(ink.shade = 8)
           == "cherry.core.freezable_test.Ink is frozen and cannot be changed.");
    assertThrown(ink.shade = 7, "not even to what it is");
    assertThrown(ink.offerValue(Ink.shadeProperty, Value(8)));
    assertThrown(ink.clearValue(Ink.shadeProperty));
    assertThrown(ink.setValue(Ink.shadeProperty, ValueOrigin.style, Value(8)));
    assertThrown(ink.clearValue(Ink.shadeProperty, ValueOrigin.style));
    assertThrown(ink.setValue(Ink.usedKey, Value(1)));
    assertThrown(ink.coerce());
    assertThrown(bindProperty(ink, Ink.shadeProperty, new Ink, Ink.shadeProperty));

    assert(ink.shade == 7 && ink.valueOrigin(Ink.shadeProperty) == ValueOrigin.local);

    // Once more changes nothing.
    ink.freeze();
    assert(ink.isFrozen && ink.shade == 7);
}

unittest
{
    // What it is made of is frozen along with it, wherever it is kept.
    auto box = new Box;
    box.ink = new Ink(2);
    box.spare = [new Ink(3), new Ink(4)];

    auto inner = new Nib;
    inner.ink = new Ink(5);
    box.rest = inner;

    box.freeze();
    assert(box.isFrozen && box.ink.isFrozen && inner.isFrozen && inner.ink.isFrozen);
    assert(box.spare[0].isFrozen && box.spare[1].isFrozen);

    // A part that is frozen already is as good as any other, and may have more owners.
    auto other = new Nib;
    other.ink = box.ink;
    other.freeze();
    assert(other.isFrozen && other.ink is box.ink);

    // And two may be made of each other.
    auto one = new Nib, two = new Nib;
    one.rest = two;
    two.rest = one;
    one.freeze();
    assert(one.isFrozen && two.isFrozen);
}

unittest
{
    // It is all or nothing: a part that cannot be frozen leaves the others alone.
    auto source = new Ink(1);
    auto bound = new Ink;
    bindProperty(bound, Ink.shadeProperty, source, Ink.shadeProperty);

    assert(collectExceptionMsg(bound.freeze())
           == "cherry.core.freezable_test.Ink cannot be frozen: its property 'shade' is bound.");

    auto box = new Box;
    box.ink = new Ink(2);
    box.spare = [bound];
    assertThrown(box.freeze());
    assert(!box.isFrozen && !box.ink.isFrozen && !bound.isFrozen);

    // Nothing has come of it, and all of them go on as before.
    source.shade = 9;
    box.ink.shade = 3;
    assert(bound.shade == 9 && box.ink.shade == 3);

    // Without the binding there is nothing in the way.
    bound.releaseBinding(Ink.shadeProperty);
    box.freeze();
    assert(box.isFrozen && bound.isFrozen && bound.shade == 9);

    auto nib = new Nib;
    nib.rest = new Hand;
    assert(collectExceptionMsg(nib.freeze()) == "cherry.core.freezable_test.Nib cannot be frozen:"
           ~ " it is made of a cherry.core.freezable_test.Hand, which cannot be frozen.");
    assert(!nib.isFrozen);
}

unittest
{
    // Nobody listens to it any more, and whoever did may leave as if nothing had
    // happened.
    auto ink = new Ink;

    int heard;
    PropertyChangedHandler listener = (CherryObject, immutable(Property), const(Value), const(Value)) { ++heard; };

    ink.onPropertyChanged ~= listener;
    ink.shade = 2;
    assert(heard == 1);

    ink.freeze();
    ink.onPropertyChanged -= listener;
    assertThrown(ink.onPropertyChanged ~= listener);
    assert(heard == 1);
}

unittest
{
    // A live object belongs to the thread that has made it, and a frozen one to all.
    auto nib = new Nib;
    nib.ink = new Ink(6);

    assert(elsewhere({ cast(void) nib.ink; }) !is null);
    assert(elsewhere({ nib.freeze(); }) !is null, "nor can another one freeze it");
    assert(!nib.isFrozen);

    nib.freeze();

    int seen;
    assert(elsewhere({ seen = nib.ink.shade; }) is null);
    assert(seen == 6);
    assert(elsewhere({ nib.ink.shade = 7; }) !is null);
    assert(elsewhere({ nib.freeze(); }) is null, "there is nothing left to do");
    assert(nib.ink.shade == 6);
}

unittest
{
    // When it has changed last can be asked, and counts what it is made of.
    auto box = new Box;
    box.ink = new Ink(2);
    box.spare = [new Ink(3)];

    auto now = Freezable.now;
    bool hasChanged()
    {
        scope (exit) now = Freezable.now;
        return box.lastChange > now;
    }

    assert(!hasChanged);
    box.ink.shade = 4;
    assert(hasChanged && !hasChanged);
    box.ink.shade = 4;
    assert(!hasChanged, "it was that already");
    box.spare[0].shade = 5;
    assert(hasChanged);

    // One that is no part of it any more does not count, and one that has come does.
    auto former = box.ink;
    box.ink = new Ink(6);
    assert(hasChanged);
    former.shade = 7;
    assert(!hasChanged);
    box.ink.shade = 8;
    assert(hasChanged);

    // Two may be made of each other, and of something else.
    auto one = new Nib, two = new Nib;
    box.rest = one;
    one.rest = two;
    two.rest = one;
    one.ink = new Ink(1);
    now = Freezable.now;
    one.ink.shade = 2;
    assert(two.lastChange > now && hasChanged);

    // Freezing is no change, and hides none that was there before.
    box.ink.shade = 9;
    immutable last = box.lastChange;
    box.freeze();
    assert(box.lastChange == last && hasChanged && !hasChanged);
}

unittest
{
    // Whoever shows something live has its thread told when that changes.  On a thread of
    // its own, because there is only one to tell on each.
    static void listen()
    {
        int told;
        Freezable.onWatchedChange({ ++told; });

        int since()
        {
            scope (exit) told = 0;
            return told;
        }

        auto box = new Box;
        box.ink = new Ink(2);
        box.spare = [new Ink(3)];
        assert(since == 0, "nobody has asked for it");

        box.watch();
        box.ink.shade = 4;
        box.spare[0].shade = 5;
        assert(since == 2);
        box.ink.shade = 4;
        assert(since == 0);

        // What becomes a part of it later is watched as well, and what that is made of.
        auto inner = new Nib;
        inner.ink = new Ink(1);
        box.rest = inner;
        assert(since == 1);
        inner.ink.shade = 2;
        assert(since == 1);

        // The others are not, and what is frozen has nothing to tell.
        auto other = new Ink(1);
        other.shade = 2;
        box.freeze();
        box.watch();
        assert(since == 0);

        // Nobody is there on another thread, until somebody says so.
        elsewhere({
            auto ink = new Ink(1);
            ink.watch();
            ink.shade = 2;
        });
        assert(since == 0);
    }

    assert(elsewhere({ listen(); }) is null);
}

unittest
{
    // A binding reads what is frozen and listens to what is not, on one and the same
    // path.
    auto nib = new Nib;
    nib.ink = new Ink(2);
    nib.ink.freeze();

    auto target = new Ink;
    bindTo(target, Ink.shadeProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"ink.shade"(nib)));
    assert(target.shade == 2);

    auto live = new Ink(3);
    nib.ink = live;
    assert(target.shade == 3);
    live.shade = 4;
    assert(target.shade == 4);

    // One that is frozen while it is listened to changes nothing about that.
    live.freeze();
    nib.ink = new Ink(5);
    assert(target.shade == 5);
    nib.ink.shade = 6;
    assert(target.shade == 6);
    nib.ink = live;
    assert(target.shade == 4);

    // The first link may be the frozen one, and then there is nothing to listen to at
    // all.  An attempt would be refused.  The property is bound all the same, until it is
    // given a value.
    nib.freeze();
    auto other = new Ink;
    bindTo(other, Ink.shadeProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"ink.shade"(nib)));
    assert(other.shade == 4 && other.hasBinding(Ink.shadeProperty));

    bindProperty(other, Ink.shadeProperty, live, Ink.shadeProperty);
    assert(other.shade == 4);
    other.shade = 7;
    assert(other.shade == 7 && !other.hasBinding(Ink.shadeProperty));
}

unittest
{
    // The same for an object of which no more is known than that it has properties.
    auto nib = new Nib;
    CherryObject source = nib;
    nib.ink = new Ink(3);
    nib.freeze();

    auto target = new Nib;
    bindTo(target, Nib.inkProperty, BindingMode.oneWay,
           (ref Trail trail) => trail.get(source, Nib.inkProperty));
    assert(target.ink is nib.ink);

    // There is no way to write to it, and whoever tries hears of it.
    auto twoWay = new Nib;
    bindProperty(twoWay, Nib.inkProperty, source, Nib.inkProperty, BindingMode.twoWay);
    assertThrown(twoWay.ink = new Ink(4));
    assert(twoWay.ink is nib.ink);
}
