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
 * What there is to listen to turns up while the closure reads: it does so by way
 * of a Trail, which notes down every object it comes past.
 *
 * Two kinds of source reach it through the same door.  A framework object
 * announces changes through CherryObject.onPropertyChanged, one event carrying
 * whichever property moved; a plain class marked with the Bindable mixin below
 * announces through one event per property.  The compiler picks between them
 * and hands over a subscribe/unsubscribe pair either way, so nothing in Binding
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
 * Wrapping the subscription in an object is what lets the two kinds of source --
 * a framework property and a Bindable member -- reach Binding through the same
 * door, and what lets a binding hold as many as there are on its way.
 */
interface SourceWatch
{
    /// Starts calling the handler when the source changes.
    void attach(void delegate() handler);

    /// Stops.  Must take off the very handler that was attached.
    void detach(void delegate() handler);
}

/**
 * Reads the value of a binding, and finds out on the way what the binding has to
 * listen to.
 *
 * `person.address.city` changes when the city does, and just as well when the
 * person moves or when somebody else takes the place of the person.  So every
 * link of the path is listened to, each on the object it was read from.  That
 * may be another object the next time, and in an expression with a condition
 * another path, so the list is put together anew with every reading.
 *
 * ---
 * bindTo(label, Label.textProperty, BindingMode.oneWay,
 *        (ref Trail trail) => Value(trail.follow!"person.address.city"(this)));
 * ---
 */
struct Trail
{
   /**
    * Reads along a path that starts at an object, by members that anybody may
    * use.
    *
    * A link that does not announce its changes, such as a plain field, is read
    * and nothing more; see announces.  So is one in a frozen object, which has none
    * to announce; see Freezable.
    */
    auto follow(string path, Owner)(Owner owner)
    {
        enum name = firstOfPath(path);
        alias read = (Owner owner) => __traits(getMember, owner, name);

        static if (name.length == path.length)
            return followLink!(name, read)(this, owner);
        else
            return follow!(path[name.length + 1 .. $])(followLink!(name, read)(this, owner));
    }

    /// Reads what a class has declared and the object keeps for it, such as a colour in
    /// a palette: `palette.of!Rating.star`.
    auto followOf(DeclaredBy, string name, Owner)(Owner owner)
    {
        alias read = (Owner owner) => __traits(getMember, owner.of!DeclaredBy, name);
        return followLink!(name, read)(this, owner);
    }

    /// Reads a property that is not known by a name, but at run time only.
    Value get(CherryObject source, immutable(Property) property)
    {
        if (source is null)
        {
            _isBroken = true;
            return Value.init;
        }

        if (!isSettled(source))
            note(source, property.name, property, () => watchProperty(source, property));

        return source.getValue(property);
    }

   /**
    * Whether a path has led through an object that is not there.
    *
    * What was read is worth nothing then, and neither is what was made of it.
    * The binding goes without a value until there is a way again.
    */
    @property bool isBroken() const pure nothrow @nogc
    {
        return _isBroken;
    }

    /// Whether a path has led through a frozen object.  What was read there is not
    /// going to change, so there may be nothing at all to listen to.
    @property bool hasSettled() const pure nothrow @nogc
    {
        return _hasSettled;
    }

    /// Where to note down what is read.  Not needed for a path on which nothing
    /// announces anything.
    package(cherry) Links* links;

private:
    void watch(string name, Owner)(Owner owner)
    {
        // Most owners are elements, and none of those can be frozen.
        static if (is(Owner : Freezable) || is(Freezable : Owner))
            if (isSettled(owner))
                return;

        static if (isAnnouncedProperty!(Owner, name))
            note(owner, name, propertyOf!(Owner, name),
                 () => watchProperty(owner, propertyOf!(Owner, name)));
        else
            note(cast(Object) owner, name, null, () => watchMember!name(owner));
    }

    void note(Object source, string member, immutable(Property) property,
              scope SourceWatch delegate() watch)
    {
        links.note(source, member, property, watch);
    }

    bool isSettled(Object source)
    {
        auto freezable = cast(Freezable) source;

        if (freezable is null || !freezable.isFrozen)
            return false;

        return _hasSettled = true;
    }

    bool _isBroken;
    bool _hasSettled;
}

/**
 * Whether objects of this class say when the member changes: it is a property of
 * a framework object, or one that a class has by mixin Bindable.
 */
enum announces(Owner, string name) = isAnnouncedProperty!(Owner, name)
    || ((is(Owner == class) || is(Owner == interface))
        && __traits(hasMember, Owner, "on" ~ capitalised(name) ~ "Changed"));

/**
 * Marks a class whose objects stay as they are from the moment a property holds
 * them.
 *
 * A path that leads through one has nothing to listen to there: what it leads to is
 * another only when the object is, and that the property announces.  So nobody has
 * to be known to such an object, and it can be shared by any number of others
 * without keeping one of them in memory.
 *
 * It holds for the class itself and not for those derived from it, which can add
 * what does change.
 */
enum constant;

private enum isAnnouncedProperty(Owner, string name) =
    is(Owner : CherryObject) && isPropertyOf!(Owner, name);

/// Whether there is anything to listen to on a path.
template announcesAny(Owner, string path)
{
    private enum name = firstOfPath(path);

    static if (announces!(Owner, name))
        enum announcesAny = true;
    else static if (name.length == path.length)
        enum announcesAny = false;
    else
        enum announcesAny = announcesAny!(typeof(__traits(getMember, Owner.init, name)),
                                          path[name.length + 1 .. $]);
}

/// The name a path begins with.
string firstOfPath(string path) pure nothrow @safe @nogc
{
    foreach (i, ch; path)
        if (ch == '.')
            return path[0 .. i];

    return path;
}

/**
 * One link of a path: reads a member of an object, and has it listened to.
 *
 * What Trail.follow does for every name of its path.  It is by itself for code
 * that can read what others cannot, such as the fields of its own class: the
 * reading is handed over along with the name.
 */
auto followLink(string name, alias read, Owner)(ref Trail trail, Owner owner)
{
    alias Result = typeof(read(owner));

    static if (is(typeof(owner is null)) && !is(Owner == E[], E))
    {
        if (owner is null)
        {
            trail._isBroken = true;

            // Something for the rest of the expression to work with.  Not 0,
            // because it may divide by it before the outcome is thrown away.
            static if (__traits(isIntegral, Result) && !is(Result == enum))
                return cast(Result) 1;
            else
                return Result.init;
        }
    }

    static if (announces!(Owner, name))
        trail.watch!name(owner);

    return read(owner);
}

/// The first link of a path, where the value has been read already.
Head followHead(string name, Owner, Head)(ref Trail trail, Owner owner, Head value)
{
    static if (announces!(Owner, name))
        trail.watch!name(owner);

    return value;
}

/**
 * What a value was read from, with a subscription for each.
 *
 * Kept from one reading to the next: what is read again stays as it is, and what
 * is not is let go.
 */
package(cherry) struct Links
{
    /// What to call when any of them changes.
    this(void delegate() changed)
    {
        _changed = changed;
    }

    @property bool empty() const pure nothrow @nogc
    {
        return _links.length == 0;
    }

    /// To be called before a reading and after it.
    void start() pure nothrow @nogc
    {
        foreach (ref link; _links)
            link.isUsed = false;
    }

    /// ditto
    void finish()
    {
        size_t used;

        foreach (ref link; _links)
        {
            if (link.isUsed)
                _links[used++] = link;
            else
                link.watch.detach(_changed);
        }

        if (used == _links.length)
            return;

        _links[used .. $] = Link.init;
        _links = _links[0 .. used];
        _links.assumeSafeAppend();
    }

    /// Lets go of everything.
    void release()
    {
        start();
        finish();
    }

private:
    void note(Object source, string member, immutable(Property) property,
              scope SourceWatch delegate() watch)
    {
        const key = cast(const(void)*) property;

        foreach (ref link; _links)
        {
            if (link.source is source && link.property is key && link.member == member)
            {
                link.isUsed = true;
                return;
            }
        }

        auto made = watch();
        made.attach(_changed);
        _links ~= Link(source, member, key, made, true);
    }

    static struct Link
    {
        Object       source;
        string       member;
        const(void)* property;
        SourceWatch  watch;
        bool         isUsed;
    }

    void delegate() _changed;
    Link[]          _links;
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
    *   read = pulls the current value out of the source, by way of the trail,
    *          so that there is something to listen to
    *   write = pushes a value back; null for a one-way binding
    *   origin = on whose behalf it writes; the program's own, unless it comes
    *            with a style or a template
    */
    this(CherryObject target,
         immutable(Property) property,
         BindingMode mode,
         Value delegate(ref Trail) read,
         void delegate(Value) write = null,
         ValueOrigin origin = ValueOrigin.local)
    in {
        assert(target !is null);
        assert(property !is null);
        assert(read !is null);
        assert(mode == BindingMode.oneWay || write !is null,
               "a two-way binding needs a way back to its source");
    }
    do {
        _target = target;
        _property = property;
        _mode = mode;
        _read = read;
        _write = write;
        _origin = origin;
        _links = Links(&sourceChanged);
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

   /**
    * The source's value right now -- what a read of the target resolves to.
    * False when the path leads through an object that is not there.
    */
    bool read(out Value value)
    {
        _links.start();

        auto trail = Trail(&_links);
        auto result = _read(trail);

        _links.finish();

        assert(!_links.empty || trail.hasSettled,
               "a binding with nothing to listen to is an assignment;"
               ~ " if the object its path starts from is not there yet,"
               ~ " nobody will say when it is");

        if (trail.isBroken)
            return false;

        value = result;
        return true;
    }

   /**
    * Sends a value the other way, for a two-way binding.  If there is no way to
    * the source at the moment, the value is lost.
    *
    * Writing to the source raises the source's own notification, which would
    * write to the target on the way; whoever calls this does that once it is
    * over.
    */
    void writeBack(Value value)
    in {
        assert(_mode == BindingMode.twoWay, "a one-way binding has no way back");
    }
    do {
        Value present;

        if (_isWriting || !read(present))
            return;

        _isWriting = true;
        scope (exit) _isWriting = false;

        _write(value);
    }

    /// Unsubscribes from every source.  Called when the target lets this go.
    void release()
    {
        _links.release();
    }

private:
    void sourceChanged()
    {
        if (!_isWriting)
            _target.updateBound(_property, this);
    }

    CherryObject              _target;
    immutable(Property)       _property;
    BindingMode               _mode;
    Value delegate(ref Trail) _read;
    void delegate(Value)      _write;
    ValueOrigin               _origin;
    Links                     _links;
    bool                      _isWriting;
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
    // cherry.core.binding, or this one name of it, should not have to know that.
    import cherry.core.binding : bindableMembers;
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
    import std.array : replace;

    immutable capital = cast(char)(name[0] - 'a' + 'A');
    immutable field = "_" ~ name;
    immutable signal = "_on" ~ capital ~ name[1 .. $] ~ "Changed";
    immutable accessor = "on" ~ capital ~ name[1 .. $] ~ "Changed";

    // An object is as mutable as whoever holds it; anything else is a copy.
    enum getter = is(const(T) : T)
        ? "@property " ~ T.stringof ~ " %() const { return "
        : "@property inout(" ~ T.stringof ~ ") %() inout { return ";

    return
        "private " ~ T.stringof ~ " " ~ field ~ ";\n"
      ~ "private Multicast!(void delegate()) " ~ signal ~ ";\n"

      ~ getter.replace("%", name) ~ field ~ "; }\n"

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
    assert(bindableMembers!Object("tag").canFind("@property inout(Object) tag() inout"));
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

/// Builds a binding and puts it in place.  For the parameters see Binding.
Binding bindTo(CherryObject target,
               immutable(Property) targetProperty,
               BindingMode mode,
               Value delegate(ref Trail) read,
               void delegate(Value) write = null)
{
    auto binding = new Binding(target, targetProperty, mode, read, write);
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
                  (ref Trail trail) => trail.get(source, sourceProperty),
                  write);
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

    /// What markup makes of `@title` for a Bindable source, in short.
    private Binding bindTitle(Probe target, Model source,
                              BindingMode mode = BindingMode.oneWay)
    {
        void delegate(Value) write;

        if (mode == BindingMode.twoWay)
            write = (Value v) { source.title = v.get!string; };

        return bindTo(target, Probe.textProperty, mode,
                      (ref Trail trail) => Value(trail.follow!"title"(source)),
                      write);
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
    // The shape an expression binding takes: one read over several sources.
    // Either moving recomputes the whole thing.
    auto left = new Model;
    auto right = new Model;
    left.count = 2;
    right.count = 3;

    auto probe = new Probe;

    bindTo(probe, Probe.numberProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"count"(left) + trail.follow!"count"(right)));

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
    static assert(!announces!(Plain, "value") && announces!(Model, "title")
                  && announces!(Probe, "text"));

    static assert(announcesAny!(Folder, "fixed.title") && announcesAny!(Folder, "model.title"));
    static assert(!announcesAny!(Plain, "value") && !announcesAny!(Folder, "fixed.classinfo"));
}

version (unittest)
{
    /// A binding as a style or a template will put it in place.
    private Binding bindTitleFrom(ValueOrigin origin, Probe target, Model source,
                                  BindingMode mode = BindingMode.oneWay)
    {
        auto binding = new Binding(target, Probe.textProperty, mode,
                                   (ref Trail trail) => Value(trail.follow!"title"(source)),
                                   (Value v) { source.title = v.get!string; },
                                   origin);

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

unittest
{
    // What the user does by way of a control.  A property on its own takes it, a
    // two-way binding carries it to the source.
    auto probe = new Probe;
    probe.setValue(Probe.textProperty, ValueOrigin.style, Value("from the style"));

    probe.offerValue(Probe.textProperty, Value("clicked"));
    assert(probe.text == "clicked" && probe.hasLocalValue(Probe.textProperty));

    auto model = titled("bound");
    bindTitle(probe, model, BindingMode.twoWay);
    probe.offerValue(Probe.textProperty, Value("clicked"));
    assert(model.title == "clicked" && probe.text == "clicked");
    assert(probe.hasBinding(Probe.textProperty));

    // What the source has made of it is what there is.
    model.onTitleChanged ~= () { if (model.title == "wrong") model.title = "right"; };
    probe.offerValue(Probe.textProperty, Value("wrong"));
    assert(probe.text == "right");
}

unittest
{
    // One that follows its source one way goes on doing so.  It is the program that
    // decides, and the property has whatever it has decided on.
    auto model = titled("bound");
    auto probe = new Probe;
    bindTitle(probe, model);

    int heard;
    probe.onPropertyChanged ~= (CherryObject, immutable(Property), const(Value), const(Value)) { ++heard; };

    probe.offerValue(Probe.textProperty, Value("clicked"));
    assert(probe.text == "bound" && probe.hasBinding(Probe.textProperty) && heard == 0);

    model.title = "decided";
    assert(probe.text == "decided");

    // The same with one of a style or a template, until the program has a value of its own.
    probe.clearValue(Probe.textProperty);
    bindTitleFrom(ValueOrigin.template_, probe, model);
    probe.offerValue(Probe.textProperty, Value("clicked"));
    assert(probe.text == "decided" && !probe.hasLocalValue(Probe.textProperty));

    probe.text = "assigned";
    probe.offerValue(Probe.textProperty, Value("clicked"));
    assert(probe.text == "clicked");
}

unittest
{
    // While the way to the source leads nowhere there is still nobody else to say what
    // the value is.
    auto root = new Folder;
    auto probe = new Probe;
    bindTo(probe, Probe.textProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"model.title"(root)));

    probe.offerValue(Probe.textProperty, Value("clicked"));
    assert(probe.text == "" && probe.hasBinding(Probe.textProperty));

    root.model = titled("there");
    assert(probe.text == "there");
}

unittest
{
    // An animation does not stand in the way, and shows what was given once it is over.
    auto probe = new Probe;
    probe.setValue(Probe.textProperty, ValueOrigin.animation, Value("moving"));
    probe.offerValue(Probe.textProperty, Value("clicked"));
    assert(probe.text == "moving");

    probe.clearValue(Probe.textProperty, ValueOrigin.animation);
    assert(probe.text == "clicked");
}

version (unittest)
{
    /// Links to follow: a model that can be another one, in one that can be too.
    private class Folder
    {
        mixin Bindable!(Folder, "inner",
                        Model,  "model",
                        bool,   "isShut");

        Model fixed;

        /// How many are listening to what a folder says.
        @property size_t heard() const
        {
            return _onInnerChanged.delegates.length + _onModelChanged.delegates.length
                 + _onIsShutChanged.delegates.length;
        }
    }

    private Model titled(string title, int count = 0)
    {
        auto model = new Model;
        model.title = title;
        model.count = count;
        return model;
    }

    /// How many are listening to a title.
    private size_t listeners(Model model)
    {
        return model._onTitleChanged.delegates.length;
    }
}

unittest
{
    // Every link counts: the last one, and each of the objects on the way.  What
    // is not on the way any more is let go.
    auto first = titled("first"), second = titled("second"), third = titled("third");

    auto inner = new Folder;
    inner.model = first;

    auto root = new Folder;
    root.inner = inner;

    auto probe = new Probe;
    bindTo(probe, Probe.textProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"inner.model.title"(root)));
    assert(probe.text == "first");

    first.title = "first again";
    assert(probe.text == "first again");

    inner.model = second;
    assert(probe.text == "second" && listeners(first) == 0 && listeners(second) == 1);

    auto other = new Folder;
    other.model = third;
    root.inner = other;
    assert(probe.text == "third" && listeners(second) == 0 && inner.heard == 0);

    second.title = "nobody is listening";
    assert(probe.text == "third");

    probe.clearValue(Probe.textProperty);
    assert(root.heard == 0 && other.heard == 0 && listeners(third) == 0);
}

unittest
{
    // A way that leads through nothing.  The property is what it would be without
    // the binding, and has its value once there is a way again.
    auto root = new Folder;

    auto probe = new Probe;
    probe.setValue(Probe.textProperty, ValueOrigin.style, Value("from the style"));

    bindTo(probe, Probe.textProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"inner.model.title"(root)));

    assert(probe.text == "from the style" && probe.hasBinding(Probe.textProperty));

    root.inner = new Folder;
    assert(probe.text == "from the style");

    root.inner.model = titled("there");
    assert(probe.text == "there");

    root.inner = null;
    assert(probe.text == "from the style");
    assert(probe.valueOrigin(Probe.textProperty) == ValueOrigin.style);

    // Assigning to it takes it off all the same.
    probe.text = "assigned";
    assert(!probe.hasBinding(Probe.textProperty) && root.heard == 0);
}

unittest
{
    // In an expression it depends on what is asked.  A path nobody took is not
    // missing, and is not listened to either; one that was makes the whole of it
    // worthless, and does no harm on the way there.
    auto root = new Folder;

    auto probe = new Probe;
    bindTo(probe, Probe.numberProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"isShut"(root)
                                      ? -1 : 100 / trail.follow!"model.count"(root)));
    assert(probe.number == 0 && root.heard == 2);

    root.isShut = true;
    assert(probe.number == -1 && root.heard == 1);

    root.isShut = false;
    root.model = titled(null, 4);
    assert(probe.number == 25);
}

unittest
{
    // Two-way.  What is assigned goes to where the path leads now, and nowhere
    // while it leads to nothing; the binding stays for when it does.
    auto root = new Folder;

    auto probe = new Probe;
    bindTo(probe, Probe.textProperty, BindingMode.twoWay,
           (ref Trail trail) => Value(trail.follow!"model.title"(root)),
           (Value v) { root.model.title = v.get!string; });

    probe.text = "lost";
    assert(probe.text == "" && probe.hasBinding(Probe.textProperty));

    auto first = titled("first"), second = titled("second");
    root.model = first;
    root.model = second;
    assert(probe.text == "second");

    probe.text = "typed in";
    assert(second.title == "typed in" && first.title == "first");
}

unittest
{
    // A source that is changed again by somebody who hears of the first change.
    auto model = titled("one");

    auto probe = new Probe;
    bindTitle(probe, model);

    probe.onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                                const(Value) oldValue, const(Value) newValue) {
        if (newValue.get!string == "two")
            model.title = "three";
    };

    model.title = "two";
    assert(probe.text == "three");
}

unittest
{
    // A plain field is read, and the object in it listened to.  Framework objects
    // and plain ones may take turns.
    auto root = new Folder;
    root.fixed = titled("fixed");

    auto probe = new Probe;
    bindTo(probe, Probe.textProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.follow!"fixed.title"(root)));

    root.fixed.title = "changed";
    assert(probe.text == "changed");

    // Two properties of one name, told apart by the object and the property.
    auto source = new Probe;
    source.number = 2;

    auto sum = new Probe;
    bindTo(sum, Probe.numberProperty, BindingMode.oneWay,
           (ref Trail trail) => Value(trail.get(source, Probe.numberProperty).get!int
                                      + trail.follow!"number"(source)));
    source.number = 5;
    assert(sum.number == 10);
}
