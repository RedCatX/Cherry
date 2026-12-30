module cherry.core.binding;

/*
 * Keeping one property in step with another.
 *
 * **The path is resolved by the compiler, not by this module.** A binding
 * written in markup as `@person.name` becomes a typed closure that reads
 * `person.name`; what arrives here is that closure, never a path string.  So a
 * misspelled path is a build error, and nothing in this file needs to know how
 * to walk one -- which is also why the same Binding will serve a runtime markup
 * loader unchanged, once something can hand it closures built from RTTI.
 *
 * Two kinds of source reach it through the same door.  A framework object
 * announces changes through CherryObject.onPropertyChanged, one event carrying
 * whichever property moved; a plain class marked with the Bindable mixin below
 * announces through one event per property.  The compiler picks between them
 * and hands Binding a subscribe/unsubscribe pair either way, so nothing here
 * knows which it got.
 */

import cherry.core.obj;
import cherry.core.rtti;
import cherry.core.property;
import cherry.core.value;

public import cherry.core.multicast;

/**
 * Which way values travel.
 *
 * There is no `oneTime`: reading once is an assignment, and markup spells it by
 * leaving the sigil off.  A binding that never listens would be an object with
 * nothing to do.
 */
enum BindingMode
{
    /// Source to target.
    oneWay,
    /// Both, with the target's writes going back to the source.
    twoWay
}

/**
 * One thing a binding listens to.
 *
 * A binding may have several: `@{ a.b + c.d }` has to recompute when either
 * side moves, and a single path is just the case of one.  Wrapping the
 * subscription in an object is what lets the two kinds of source -- a framework
 * property and a Bindable member -- reach Binding through the same door, and
 * what lets a binding hold as many as the markup named.
 */
interface SourceWatch
{
    /// Starts calling the handler when the source changes.
    void attach(void delegate() handler);

    /// Stops.  Must take off the very handler that was attached.
    void detach(void delegate() handler);
}

/**
 * One live connection between a source and a target property.
 *
 * Built by generated code, held by the target, released when the target's
 * property is written to, cleared, or bound to something else.
 *
 * **It holds the target alive through the closure it gave the source.** An
 * element dropped from the tree stays reachable while its source lives; weak
 * events would fix that and are their own piece of work.  Detaching -- through
 * clearValue, or by binding the property to something else -- releases it.
 */
final class Binding : PropertyBinding
{
   /**
    * Params:
    *   target = the object whose property follows the source
    *   property = the property on it
    *   mode = which way values travel
    *   read = pulls the current value out of the source
    *   write = pushes a value back; null for a one-way binding
    *   sources = everything whose change means the value must be read again
    *   origin = on whose behalf it writes; the program's own, unless it comes
    *            with a style or a template
    */
    this(CherryObject target,
         immutable(Property) property,
         BindingMode mode,
         Value delegate() read,
         void delegate(Value) write,
         SourceWatch[] sources,
         ValueOrigin origin = ValueOrigin.local)
    in {
        assert(target !is null);
        assert(property !is null);
        assert(read !is null);
        assert(sources.length > 0, "a binding with nothing to listen to is an assignment");
        assert(mode == BindingMode.oneWay || write !is null,
               "a two-way binding needs a way back to its source");
        assert(mode == BindingMode.oneWay || sources.length == 1,
               "only a single source can be written back to");
    }
    do {
        _target = target;
        _property = property;
        _mode = mode;
        _read = read;
        _write = write;
        _sources = sources;
        _origin = origin;

        _handler = &sourceChanged;

        foreach (source; _sources)
            source.attach(_handler);
    }

    /// The object this binding writes into.
    @property CherryObject target() { return _target; }

    /// The property on it.
    @property immutable(Property) property() { return _property; }

    /// ditto
    @property BindingMode mode() { return _mode; }

    /// ditto
    @property bool twoWay() { return _mode == BindingMode.twoWay; }

    /// ditto
    @property ValueOrigin origin() { return _origin; }

    /// The source's value right now -- what a read of the target resolves to.
    Value read()
    {
        return _read();
    }

   /**
    * Sends a value the other way, for a two-way binding.
    *
    * Guarded against coming straight back: writing to the source raises the
    * source's own notification, which lands in sourceChanged, which would write
    * to the target and start again.  One flag covers both directions, because
    * either of them entered from the other is the loop.
    */
    void writeBack(Value value)
    in {
        assert(_mode == BindingMode.twoWay, "a one-way binding has no way back");
    }
    do {
        if (_settling)
            return;

        _settling = true;
        scope (exit) _settling = false;

        _write(value);
    }

    /// Unsubscribes from every source.  Called when the target lets this go.
    void release()
    {
        foreach (source; _sources)
            source.detach(_handler);

        _sources = null;
    }

private:
    void sourceChanged()
    {
        if (_settling)
            return;

        _settling = true;
        scope (exit) _settling = false;

        _target.applyBoundValue(_property, _origin, _read());
    }

    CherryObject                   _target;
    immutable(Property)            _property;
    BindingMode                    _mode;
    Value delegate()               _read;
    void delegate(Value)           _write;
    SourceWatch[]                  _sources;
    ValueOrigin                    _origin;
    void delegate()                _handler;
    bool                           _settling;
}

/**
 * Makes a plain class bindable: storage, a property pair and a change event for
 * each name given.
 *
 * ---
 * class Person
 * {
 *     mixin Bindable!(string, "name",
 *                     int,    "age");
 * }
 * ---
 *
 * **No base class, on purpose.** A model deriving from CherryObject would
 * inherit thread affinity with everything else -- getValue and setValue begin
 * with verifyAccess -- so it could not be built on a worker thread and handed
 * to the window.  It would also carry a property registry, metadata resolution
 * and a value-precedence walk that a data object never uses.
 *
 * What this generates instead is **one event per property**, so a binding
 * subscribes to exactly what it watches.  That is the part
 * INotifyPropertyChanged cannot do: one event carrying a name leaves every
 * observer filtering strings.  Here the compiler writes both ends and no string
 * is involved at all.
 *
 * The backing field's name is the generator's business, which is why the
 * declaration carries no underscore -- nothing outside ever spells it.
 */
mixin template Bindable(Fields...)
{
    static assert(Fields.length % 2 == 0,
                  "Bindable takes a type and a name for each property");

    // Brought in here rather than required of the caller: the generated members
    // name Multicast and eventAccessor, and a class that merely imports
    // cherry.core.binding should not have to know that.
    import cherry.core.multicast : Multicast, event, eventAccessor;

    static foreach (i; 0 .. Fields.length / 2)
        mixin(bindableMembers!(Fields[i * 2])(Fields[i * 2 + 1]));
}

/*
 * The text of one bindable property: storage, accessors and the event.
 *
 * A function rather than a template so the whole declaration reads in one
 * place, and so it can be tested without a class around it.
 */
string bindableMembers(T)(string name)
in {
    assert(name.length > 0, "a bindable property needs a name");
    assert(name[0] >= 'a' && name[0] <= 'z',
           "a property is named as its accessor, which starts lowercase: " ~ name);
}
do {
    immutable capital = cast(char)(name[0] - 'a' + 'A');
    immutable field = "_" ~ name;
    immutable signal = "_on" ~ capital ~ name[1 .. $] ~ "Changed";
    immutable accessor = "on" ~ capital ~ name[1 .. $] ~ "Changed";

    return
        "private " ~ T.stringof ~ " " ~ field ~ ";\n"
      ~ "private Multicast!(void delegate()) " ~ signal ~ ";\n"

      ~ "@property " ~ T.stringof ~ " " ~ name ~ "() const { return " ~ field ~ "; }\n"

      ~ "@property void " ~ name ~ "(" ~ T.stringof ~ " value)\n"
      ~ "{\n"
        // Only an effective change is announced -- the same rule the property
        // system follows, and the one that keeps a two-way binding from
        // bouncing a value it just received back again.
      ~ "    if (" ~ field ~ " == value)\n"
      ~ "        return;\n"
      ~ "    " ~ field ~ " = value;\n"
      ~ "    if (!" ~ signal ~ ".empty)\n"
      ~ "        " ~ signal ~ "();\n"
      ~ "}\n"

      ~ "@event auto " ~ accessor ~ "() { return eventAccessor(&" ~ signal ~ "); }\n";
}

unittest
{
    // The text is the whole of what the mixin does, so it is worth reading in a
    // test rather than only through a class.
    immutable text = bindableMembers!string("name");

    assert(text.canFind("private string _name;"));
    assert(text.canFind("@property string name() const"));
    assert(text.canFind("@property void name(string value)"));
    assert(text.canFind("@event auto onNameChanged()"),
           "the accessor a binding subscribes to");
    assert(text.canFind("if (_name == value)"), "only an effective change is announced");
}

version (unittest) import std.algorithm.searching : canFind;

/*
 * Watching one property of a framework object.
 *
 * The narrowing lives here: such an object announces every property through one
 * event, so this filters it down to the one being watched.  The wrapper is kept
 * because detaching needs the very delegate that was attached.
 */
private final class PropertyWatch : SourceWatch
{
    this(CherryObject source, immutable(Property) property)
    {
        _source = source;
        _property = property;
    }

    void attach(void delegate() handler)
    {
        _wrapper = (CherryObject, immutable(Property) changed, const(Value), const(Value))
        {
            if (changed is _property)
                handler();
        };

        _source.onPropertyChanged ~= _wrapper;
    }

    void detach(void delegate())
    {
        if (_wrapper !is null)
        {
            _source.onPropertyChanged -= _wrapper;
            _wrapper = null;
        }
    }

private:
    CherryObject            _source;
    immutable(Property)     _property;
    PropertyChangedHandler  _wrapper;
}

/// Watches one property of a framework object.
SourceWatch watchProperty(CherryObject source, immutable(Property) property)
in {
    assert(source !is null && property !is null);
}
do {
    return new PropertyWatch(source, property);
}

/*
 * Watching one member of a class marked Bindable.
 *
 * No filtering: such a class has an event per property, so the subscription is
 * already exactly what is wanted.  That precision is the whole reason the mixin
 * generates an event each rather than one carrying a name.
 */
private final class MemberWatch(string member, S) : SourceWatch
{
    this(S source) { _source = source; }

    void attach(void delegate() handler)
    {
        _handler = handler;
        mixin("_source.on" ~ capitalised(member) ~ "Changed ~= handler;");
    }

    void detach(void delegate())
    {
        if (_handler !is null)
        {
            mixin("_source.on" ~ capitalised(member) ~ "Changed -= _handler;");
            _handler = null;
        }
    }

private:
    S               _source;
    void delegate() _handler;
}

/// Watches one member of a Bindable class.
SourceWatch watchMember(string member, S)(S source)
in {
    assert(source !is null);
}
do {
    static assert(__traits(hasMember, S, "on" ~ capitalised(member) ~ "Changed"),
                  S.stringof ~ "." ~ member ~ " cannot be watched: no on"
                  ~ capitalised(member) ~ "Changed.  Declare the property with "
                  ~ "mixin Bindable so it announces its changes.");

    return new MemberWatch!(member, S)(source);
}

/// The name of the event that announces a member's changes.
string capitalised(string name) pure
in {
    assert(name.length > 0);
}
do {
    return cast(char)(name[0] - 'a' + 'A') ~ name[1 .. $];
}

/**
 * Builds a binding and puts it in place -- the one entry point generated code
 * uses, whatever shape the markup had.
 *
 * A single path passes one watch; an expression passes one per source it names.
 * Everything else about them is the same, which is why there is one function.
 */
Binding bindTo(CherryObject target,
               immutable(Property) targetProperty,
               BindingMode mode,
               Value delegate() read,
               void delegate(Value) write,
               SourceWatch[] sources...)
{
    auto binding = new Binding(target, targetProperty, mode, read, write, sources.dup);
    target.setBinding(targetProperty, binding);
    return binding;
}

/**
 * Binds one framework property to another.
 *
 * The control-to-control case, which is common enough to be worth a name of its
 * own -- and short enough that generated code reads as what it means.
 */
Binding bindProperty(CherryObject target,
                     immutable(Property) targetProperty,
                     CherryObject source,
                     immutable(Property) sourceProperty,
                     BindingMode mode = BindingMode.oneWay)
{
    void delegate(Value) write;

    if (mode == BindingMode.twoWay)
        write = (Value v) { source.setValue(sourceProperty, v); };

    return bindTo(target, targetProperty, mode,
                  () => source.getValue(sourceProperty),
                  write,
                  watchProperty(source, sourceProperty));
}

version (unittest)
{
   /*
    * A plain model -- no base class, which is the point of Bindable.
    */
    private class Model
    {
        mixin Bindable!(string, "title",
                        int,    "count");
    }

   /*
    * And a framework object to be the target, and sometimes the source.
    */
    private final class Probe : CherryObject
    {
        shared static this()
        {
            PropertyMetadata textMeta;
            textMeta.defaultValue = Value("");
            textProperty = Property.register("text", getRtti!string(), getRtti!Probe(), textMeta);

            PropertyMetadata numberMeta;
            numberMeta.defaultValue = Value(0);
            numberProperty = Property.register("number", getRtti!int(), getRtti!Probe(), numberMeta);
        }

        static immutable(Property) textProperty;
        static immutable(Property) numberProperty;

        @property string text() const { return getValue(textProperty).get!string; }
        @property void text(string value) { setValue(textProperty, Value(value)); }

        @property int number() const { return getValue(numberProperty).get!int; }
        @property void number(int value) { setValue(numberProperty, Value(value)); }
    }

   /// The shape the compiler will emit for a Bindable source.
    private Binding bindTitle(Probe target, Model source,
                              BindingMode mode = BindingMode.oneWay)
    {
        void delegate(Value) write;

        if (mode == BindingMode.twoWay)
            write = (Value v) { source.title = v.get!string; };

        return bindTo(target, Probe.textProperty, mode,
                      () => Value(source.title),
                      write,
                      watchMember!"title"(source));
    }
}

unittest
{
    // A plain model drives a framework property.
    auto model = new Model;
    model.title = "first";

    auto probe = new Probe;
    bindTitle(probe, model);

    assert(probe.text == "first", "the source is read once as the binding goes on");
    assert(probe.hasBinding(Probe.textProperty));

    model.title = "second";
    assert(probe.text == "second");

    // Writing the same value again is not a change, so nothing travels.
    model.title = "second";
    assert(probe.text == "second");
}

unittest
{
    // One framework object driving another, through the single change event
    // narrowed to one property.
    auto source = new Probe;
    auto target = new Probe;

    source.text = "before";
    bindProperty(target, Probe.textProperty, source, Probe.textProperty);
    assert(target.text == "before");

    source.text = "after";
    assert(target.text == "after");

    // A different property of the same source is not this binding's business.
    source.number = 5;
    assert(target.text == "after");
}

unittest
{
    // Two-way: the target's writes reach the source, and do not come back
    // round.  Without the guard this recurses until the stack runs out.
    auto model = new Model;
    auto probe = new Probe;

    bindTitle(probe, model, BindingMode.twoWay);

    model.title = "from the source";
    assert(probe.text == "from the source");

    probe.text = "from the target";
    assert(model.title == "from the target", "carried the other way");
    assert(probe.text == "from the target", "and the target shows what it sent");
}

unittest
{
    // Assigning to a one-way bound property replaces the binding: writing to it
    // is how you say you want the value and not the connection.
    auto model = new Model;
    model.title = "bound";

    auto probe = new Probe;
    bindTitle(probe, model);

    probe.text = "typed in";
    assert(!probe.hasBinding(Probe.textProperty));
    assert(probe.text == "typed in");

    model.title = "nobody is listening";
    assert(probe.text == "typed in");
}

unittest
{
    // Clearing takes the binding off with the value.
    auto model = new Model;
    model.title = "bound";

    auto probe = new Probe;
    bindTitle(probe, model);

    probe.clearValue(Probe.textProperty);
    assert(!probe.hasBinding(Probe.textProperty));
    assert(probe.text == "", "back to the default underneath");

    model.title = "after the release";
    assert(probe.text == "", "and the source no longer reaches it");
}

unittest
{
    // Binding a property that is already bound releases the first one, so a
    // property follows one source at a time.
    auto first = new Model;
    auto second = new Model;
    first.title = "first";
    second.title = "second";

    auto probe = new Probe;
    bindTitle(probe, first);
    bindTitle(probe, second);

    assert(probe.text == "second");

    first.title = "the old source";
    assert(probe.text == "second", "the first binding was let go");
}

unittest
{
    // What Bindable generates, seen from the outside: an ordinary property
    // pair, and an event that fires only on an effective change.
    auto model = new Model;
    int heard;

    model.onTitleChanged ~= () { ++heard; };

    assert(model.title is null, "the type's own default");

    model.title = "one";
    assert(model.title == "one" && heard == 1);

    model.title = "one";
    assert(heard == 1, "the same value is not a change");

    model.count = 3;
    assert(model.count == 3 && heard == 1, "and each property has its own event");
}

unittest
{
    // The shape an expression binding takes: one read over several sources, and
    // a watch on each.  Either moving recomputes the whole thing.
    auto left = new Model;
    auto right = new Model;
    left.count = 2;
    right.count = 3;

    auto probe = new Probe;

    bindTo(probe, Probe.numberProperty, BindingMode.oneWay,
           () => Value(left.count + right.count),
           null,
           watchMember!"count"(left),
           watchMember!"count"(right));

    assert(probe.number == 5);

    left.count = 10;
    assert(probe.number == 13, "recomputed from the left");

    right.count = 20;
    assert(probe.number == 30, "and from the right");

    // Releasing lets go of every source, not just the first.
    probe.clearValue(Probe.numberProperty);
    left.count = 100;
    right.count = 100;
    assert(probe.number == 0, "back to the default, and deaf to both");
}

unittest
{
    // A member that does not announce itself cannot be watched, and says so
    // while compiling rather than by quietly never updating.
    static class Plain { int value; }

    static assert(!__traits(compiles, watchMember!"value"(new Plain)));
}

version (unittest)
{
    /// A binding as a style or a template will put it in place.
    private Binding bindTitleFrom(ValueOrigin origin, Probe target, Model source,
                                  BindingMode mode = BindingMode.oneWay)
    {
        auto binding = new Binding(target, Probe.textProperty, mode,
                                   () => Value(source.title),
                                   (Value v) { source.title = v.get!string; },
                                   [watchMember!"title"(source)], origin);

        target.setBinding(Probe.textProperty, binding);
        return binding;
    }
}

unittest
{
    // A style's binding is covered by an assignment, not taken off by it: the
    // program sets its own text, clears it, and the style's is there again,
    // up to date.
    auto model = new Model;
    model.title = "from the style";

    auto probe = new Probe;
    bindTitleFrom(ValueOrigin.style, probe, model);
    assert(probe.text == "from the style" && probe.hasBinding(Probe.textProperty));

    probe.text = "assigned";
    assert(probe.text == "assigned" && !probe.hasBinding(Probe.textProperty));

    model.title = "moved on";
    assert(probe.text == "assigned");

    probe.clearValue(Probe.textProperty);
    assert(probe.text == "moved on" && probe.hasBinding(Probe.textProperty));

    model.title = "and on";
    assert(probe.text == "and on");

    // Taking the style off takes its binding with it.
    probe.clearValue(Probe.textProperty, ValueOrigin.style);
    model.title = "nobody is listening";
    assert(probe.text == "" && !probe.hasBinding(Probe.textProperty));
}

unittest
{
    // The program's binding and a style's live side by side, each writing its
    // own value.
    auto mine = new Model;
    auto styled = new Model;
    mine.title = "mine";
    styled.title = "styled";

    auto probe = new Probe;
    bindTitle(probe, mine);
    bindTitleFrom(ValueOrigin.style, probe, styled);
    assert(probe.text == "mine");

    styled.title = "styled again";
    assert(probe.text == "mine");

    probe.clearValue(Probe.textProperty);
    assert(probe.text == "styled again");
}

unittest
{
    // A two-way binding inside a template takes assignments to its source, the
    // way the program's own does.
    auto model = new Model;
    model.title = "start";

    auto probe = new Probe;
    bindTitleFrom(ValueOrigin.template_, probe, model, BindingMode.twoWay);

    probe.text = "typed in";
    assert(model.title == "typed in" && probe.text == "typed in");
    assert(!probe.hasLocalValue(Probe.textProperty));
}

unittest
{
    // An assignment replaces the program's binding even while an animation
    // covers them both.
    auto model = new Model;
    model.title = "bound";

    auto probe = new Probe;
    bindTitle(probe, model);
    probe.setValue(Probe.textProperty, ValueOrigin.animation, Value("moving"));

    probe.text = "assigned";
    model.title = "nobody is listening";
    assert(probe.text == "moving");

    probe.clearValue(Probe.textProperty, ValueOrigin.animation);
    assert(probe.text == "assigned");
}
