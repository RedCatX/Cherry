module cherry.ui.templates;

/*
 * Of cherry.ui this module imports style.d and styledelement.d, and nothing
 * else may be added.  A template is a description like a style: it knows what to
 * make and what to set, and neither the tree nor the control that will show it.
 * Control, which does, imports this module.
 */

import std.functional : toDelegate;

import cherry.core.juice.convert : juiceContentOf;
import cherry.core.obj;
import cherry.core.property;
import cherry.core.threading : DispatcherObject;
import cherry.core.value;
import cherry.ui.style;
import cherry.ui.styledelement;

/**
 * One of the elements a template builds a control of: its class, the values for
 * its properties and the place it goes to.
 *
 * It is not the element.  Every control with the template gets one of its own,
 * made after this description.
 */
class Part : SetterList
{
    /// What the control finds it by, or null when it need not be found.
    final @property string name() const pure nothrow @nogc
    {
        return _name;
    }

    /// The part it is in, or null for the topmost one.
    final @property inout(Part) parent() inout pure nothrow @nogc
    {
        return _parent;
    }

    /// Its number in the template, the first one being 1; see Subject.get.
    final @property size_t index() const pure nothrow @nogc
    {
        return _index;
    }

    /// Has something done with every element that is made for this part, before
    /// it gets its values and its place.
    final void prepare(void delegate(StyledElement) prepare)
    in {
        assert(prepare !is null);
    }
    do {
        verifyOpen();
        _preparations ~= prepare;
    }

protected:
    this(TypeInfo_Class target)
    {
        super(target);
    }

    override @property bool maySetStyle() const
    {
        return true;
    }

private:
    Template _template;
    Part     _parent;
    string   _name;
    size_t   _index;

    // Makes the element, and puts it into the one made for the parent.
    StyledElement delegate()                    _make;
    void delegate(StyledElement)[]              _preparations;
    void delegate(StyledElement, StyledElement) _join;
}

/**
 * What changes about the parts of a control for as long as a condition holds.
 * The State of a style is the same for the control itself.
 *
 * Of several that are on, the last one that says something about a property of a
 * part counts.
 */
class PartState : DispatcherObject
{
    this(Condition condition)
    in {
        assert(condition !is null);
    }
    do {
        _switch = new Switch(condition);
    }

    /// What this state sets of a part.
    final SetterList opIndex(Part part)
    in {
        assert(part !is null);
    }
    do {
        foreach (ref change; _changes)
            if (change.part is part)
                return change.setters;

        return add(part, new PartSetters(part.target));
    }

private:
    SetterList add(Part part, SetterList setters)
    {
        verifyAccess();

        if (_inUse)
            throw new Exception("A template cannot be changed once a control uses it.");
        if (_template !is null && part._template !is _template)
            throw new Exception("The part belongs to another template.");

        _changes ~= Change(part, setters);
        return setters;
    }

    static struct Change
    {
        Part       part;
        SetterList setters;
    }

    Template _template;
    Switch   _switch;
    Change[] _changes;
    bool     _inUse;
}

/// The values a state has for one part.
private class PartSetters : SetterList
{
    this(TypeInfo_Class target)
    {
        super(target);
    }

protected:
    override @property bool maySetStyle() const
    {
        return true;
    }
}

/**
 * What a control is made of: the parts to build it from, what they take from
 * the control, and states that change them.
 *
 * ---
 * auto look = new TemplateFor!Button;
 *
 * auto border = look.add!Border("border");
 * border.background = b => b.background;
 * border.cornerRadius = 4;
 *
 * auto presenter = border.add!ContentPresenter;
 * presenter.margin = b => b.padding;
 *
 * look.when(b => b.isMouseOver)[border].background = lighter;
 *
 * button.template_ = look;
 * ---
 *
 * A function in place of a value works it out from the control, which is `b`
 * here, and again whenever something it was worked out from changes.  It can
 * look at the parts as well: `b[border].isMouseOver`.
 *
 * What a template sets are its parts and never the control.  How the control
 * itself is changed by a state is for the style to say, and the style is also
 * how a template gets to all the buttons there are: `template_` is a property
 * like any other.
 *
 * One template serves any number of controls, knows none of them and cannot be
 * changed once it is in use; see Style, for which the same is true.  What each
 * control has for itself are the parts.
 *
 * This class works with properties and values.  TemplateFor is the same with
 * the names and types of one class of controls.
 */
class Template : DispatcherObject
{
    /// Markup goes by this, as with Style.For.
    alias For = TemplateFor;

    this(TypeInfo_Class target)
    in {
        assert(target !is null);
    }
    do {
        _target = target;
    }

    /// The class it is for; what is derived from that class can have it as well.
    final @property TypeInfo_Class target() pure nothrow @nogc
    {
        return _target;
    }

   /**
    * Adds a part.
    *
    * Params:
    *   part = the part, not added to anything yet
    *   parent = the part it goes into, or null if it is the topmost, of which
    *            there is only one
    *   name = what the control finds it by, or null; no other part has it
    *   make = makes the element
    *   join = puts the element, given second, into that of the parent
    */
    final void add(Part part, Part parent, string name, StyledElement delegate() make,
                   void delegate(StyledElement, StyledElement) join)
    in {
        assert(part !is null && part._template is null);
        assert(make !is null && (join !is null || parent is null));
    }
    do {
        verifyOpen();

        if (parent is null && _parts.length)
            throw new Exception("A template for " ~ target.name ~ " has one part at the top.");
        if (parent !is null && parent._template !is this)
            throw new Exception("The part to put it into belongs to another template.");
        if (name.length)
            foreach (known; _parts)
                if (known._name == name)
                    throw new Exception("There are two parts named '" ~ name
                        ~ "' in a template for " ~ target.name ~ ".");

        _parts ~= part;
        part._template = this;
        part._parent = parent;
        part._name = name;
        part._index = _parts.length;
        part._make = make;
        part._join = join;
    }

    /// Adds a state, after and therefore above those that are there.
    final void add(PartState state)
    in {
        assert(state !is null && state._template is null);
    }
    do {
        verifyOpen();

        foreach (ref change; state._changes)
            if (change.part._template !is this)
                throw new Exception("The state is about a part of another template.");

        state._template = this;
        _states ~= state;
    }

    /// Adds a new state with this condition and returns it to be filled in.
    final PartState when(Condition condition)
    {
        auto state = new PartState(condition);
        add(state);
        return state;
    }

package(cherry.ui):
   /*
    * Builds the parts for a control.  They are put together and have their
    * values, and nobody shows them yet.
    */
    final Parts build(StyledElement owner)
    {
        auto rules = this.rules;
        auto objects = new CherryObject[](_parts.length);

        foreach (i, part; _parts)
        {
            auto element = part._make();

            foreach (prepare; part._preparations)
                prepare(element);

            objects[i] = element;
        }

        auto parts = new Parts(this, objects, new Styling(owner, ValueOrigin.template_, objects));

        foreach (i; 0 .. objects.length)
            parts.at(i).madeFor(owner, parts._styling, i + 1);

        // The values first: with nothing around it an element is quick to set.
        parts._styling.apply(rules);

        foreach (i, part; _parts)
            if (part._parent !is null)
                part._join(parts.at(part._parent._index - 1), parts.at(i));

        return parts;
    }

private:
    void verifyOpen()
    {
        verifyAccess();

        if (_rules !is null)
            throw new Exception("A template cannot be changed once a control uses it.");
    }

    /// Worked out for the first control and used for all of them.
    Rules rules()
    {
        verifyAccess();

        if (_rules !is null)
            return _rules;

        auto rules = new Rules(this, "template for " ~ target.name);

        foreach (part; _parts)
        {
            foreach (setter; part._setters)
                rules.replace(part._index, setter);

            part._inUse = true;
        }

        foreach (state; _states)
        {
            foreach (ref change; state._changes)
            {
                foreach (setter; change.setters._setters)
                    rules.add(change.part._index, setter, state._switch);

                change.setters._inUse = true;
            }

            state._inUse = true;
        }

        rules.finish();
        return _rules = rules;
    }

    TypeInfo_Class _target;
    Part[]         _parts;
    PartState[]    _states;
    Rules          _rules;
}

/**
 * A template written with the names of a class of controls: see Template for an
 * example.  The names and types are checked by the build.
 */
class TemplateFor(T : StyledElement) : Template
{
    this()
    {
        super(typeid(T));
    }

    /// Whether an object of this class, written in markup, is to be a part.
    enum owns(P) = isOwned!P;

    alias add = Template.add;

   /**
    * Adds the topmost part, which is all the control shows, and returns it to be
    * filled in.
    *
    * Params:
    *   P = its class
    *   name = what the control finds it by
    *   prepare = does whatever cannot be said by giving its properties a value;
    *             see PartFor.prepare
    */
    final PartFor!(P, T) add(P : StyledElement)(string name = null, void delegate(P) prepare = null)
    {
        auto part = new PartFor!(P, T);
        add(part, null, name, toDelegate(&make!P), null);

        if (prepare !is null)
            part.prepare(prepare);

        return part;
    }

    /// ditto
    final PartFor!(P, T) add(P : StyledElement)(void delegate(P) prepare)
    {
        return add!P(null, prepare);
    }

    /// Adds a state and returns it to be filled in.
    final PartStateFor!T when(bool delegate(Watched!T) condition)
    {
        auto state = new PartStateFor!T(condition);
        add(state);
        return state;
    }
}

/// A part that is a P, in a template for a T.
class PartFor(P : StyledElement, T : StyledElement) : Part
{
    alias PartType = P;

    private this()
    {
        super(typeid(P));
    }

   /**
    * Adds a part inside of this one, where the markup would put it: into the
    * default property of the class.  With the name of another property it goes
    * there: `grid.add!(RowDefinition, "rows")`.
    *
    * For the parameters see TemplateFor.add.
    */
    final PartFor!(C, T) add(C : StyledElement, string property = juiceContentOf!P)
                            (string name = null, void delegate(C) prepare = null)
    if (property.length && __traits(hasMember, P, property))
    {
        auto part = new PartFor!(C, T);

        _template.add(part, this, name, toDelegate(&make!C), (StyledElement parent, StyledElement child) {
            auto place = cast(P) parent;
            auto element = cast(C) child;

            static if (__traits(compiles, __traits(getMember, place, property).add(element)))
                __traits(getMember, place, property).add(element);
            else
                __traits(getMember, place, property) = element;
        });

        if (prepare !is null)
            part.prepare(prepare);

        return part;
    }

    /// ditto
    final PartFor!(C, T) add(C : StyledElement, string property = juiceContentOf!P)
                            (void delegate(C) prepare)
    if (property.length && __traits(hasMember, P, property))
    {
        return add!(C, property)(null, prepare);
    }

   /**
    * Has something done with every P that is made for a control: what cannot be
    * said by giving its properties a value.  It has neither its values nor its
    * place then, and there is no telling which control it will be for.
    */
    final void prepare(void delegate(P) prepare)
    in {
        assert(prepare !is null);
    }
    do {
        Part.prepare((StyledElement element) { prepare(cast(P) element); });
    }

    mixin NamedSetters!(P, T);
}

/// A state in a template for a T.
class PartStateFor(T : StyledElement) : PartState
{
    this(bool delegate(Watched!T) condition)
    in {
        assert(condition !is null);
    }
    do {
        super((ref Subject subject) => condition(Watched!T(subject)));
    }

    /// What this state sets of a part, to be assigned like the properties of it.
    final PartSettersFor!(P, T) opIndex(P)(PartFor!(P, T) part)
    in {
        assert(part !is null);
    }
    do {
        alias Setters = PartSettersFor!(P, T);

        foreach (ref change; _changes)
            if (change.part is part)
                if (auto setters = cast(Setters) change.setters)
                    return setters;

        auto setters = new Setters;
        add(part, setters);
        return setters;
    }
}

/// ditto
class PartSettersFor(P : StyledElement, T : StyledElement) : PartSetters
{
    private this()
    {
        super(typeid(P));
    }

    mixin NamedSetters!(P, T);
}

private StyledElement make(P)()
{
    static assert(__traits(compiles, new P), P.stringof ~ " cannot be made without arguments");

    return new P;
}

/**
 * What a template has built for one control, and what keeps the values of it up
 * to date.
 */
package(cherry.ui) final class Parts
{
    /// The template they were built from.
    @property inout(Template) source() inout pure nothrow @nogc
    {
        return _source;
    }

    /// The part that all the others are in, or null if the template has none.
    @property StyledElement top()
    {
        return _objects.length ? at(0) : null;
    }

    /// The part with this name, or null.
    StyledElement find(string name)
    {
        foreach (i, part; _source._parts)
            if (part._name.length && part._name == name)
                return at(i);

        return null;
    }

    /// The first part that is a P and that the test lets through, or null.
    P find(P)(scope bool delegate(P) test)
    {
        foreach (object; _objects)
            if (auto part = cast(P) object)
                if (test(part))
                    return part;

        return null;
    }

    /// To be called when a property of the control has changed.
    void ownerChanged(immutable(Property) property)
    {
        _styling.propertyChanged(property);
    }

    /// The control has no more use for them.
    void drop()
    {
        foreach (i; 0 .. _objects.length)
            at(i).madeFor(null);

        _styling.release();
    }

private:
    this(Template source, CherryObject[] objects, Styling styling)
    {
        _source = source;
        _objects = objects;
        _styling = styling;
    }

    StyledElement at(size_t i)
    {
        return cast(StyledElement) _objects[i];
    }

    Template       _source;
    CherryObject[] _objects;
    Styling        _styling;
}

version (unittest)
{
    import std.algorithm.comparison : equal;
    import std.algorithm.iteration : map;
    import std.exception : assertThrown;

    import cherry.core.binding : Bindable;
    import cherry.core.juice.convert : juiceContent;
    import cherry.core.rtti;

    /// Something from outside.
    private final class Model
    {
        mixin Bindable!(int,  "count",
                        bool, "isOn");

        @property size_t heard() const
        {
            return _onCountChanged.delegates.length + _onIsOnChanged.delegates.length;
        }
    }

    /// What a panel has for its children.
    private final class Boxes
    {
        void add(Box box) { items ~= box; }

        Box[] items;
    }

    /// Something with a few properties that others like it can be put into.
    @juiceContent("inside")
    private class Box : StyledElement
    {
        shared static this()
        {
            PropertyMetadata number;
            number.defaultValue = Value(0);
            PropertyMetadata flag;
            flag.defaultValue = Value(false);

            colorProperty = Property.register("color", getRtti!int(), getRtti!Box(), number);
            sizeProperty = Property.register("size", getRtti!float(), getRtti!Box());
            onProperty = Property.register("on", getRtti!bool(), getRtti!Box(), flag);
            modelProperty = Property.register("model", getRtti!Model(), getRtti!Box());
        }

        static immutable(Property) colorProperty, sizeProperty, onProperty, modelProperty;

        @property int color() const { return getValue(colorProperty).get!int; }
        @property void color(int value) { setValue(colorProperty, Value(value)); }
        @property float size() const { return getValue(sizeProperty).get!float; }
        @property void size(float value) { setValue(sizeProperty, Value(value)); }
        @property bool on() const { return getValue(onProperty).get!bool; }
        @property void on(bool value) { setValue(onProperty, Value(value)); }

        @property Model model() const { return getValue(modelProperty).get!Model; }
        @property void model(Model value) { setValue(modelProperty, Value(value)); }

        this() { inside = new Boxes; }

        Boxes inside;
        int   plain;

        // What a control does with its template.
        void use(Template look)
        {
            parts = look.build(this);
        }

        T part(T = Box)(string name) { return cast(T) parts.find(name); }

        protected override void propertyChangedInternal(immutable(Property) property,
                                                        ref immutable(PropertyMetadata) metadata,
                                                        const(Value) oldValue,
                                                        const(Value) newValue)
        {
            super.propertyChangedInternal(property, metadata, oldValue, newValue);

            if (parts !is null)
                parts.ownerChanged(property);
        }

        Parts parts;
    }

    /// One that takes a single thing.
    @juiceContent("content")
    private class Case : Box
    {
        Box content;
    }

    private final class Knob : Box
    {
    }

    /// And one with no room for anything.
    @juiceContent("")
    private final class Solid : Box
    {
    }
}

unittest
{
    // The parts are made for each control, in one another as the template has
    // them, with values of their own and values from the control.
    auto look = new TemplateFor!Knob;

    auto frame = look.add!Case("frame");
    frame.color = 1;
    frame.size = b => b.size + 1;

    auto row = frame.add!Box((Box box) { box.plain = 7; });
    row.color = b => b.color * 10;
    row.add!Box("left").on = true;
    row.add!Knob("right");

    auto first = new Knob;
    auto second = new Knob;
    first.size = 2;
    first.color = 3;
    first.use(look);
    second.use(look);

    auto shown = cast(Case) first.parts.top;
    assert(shown !is null && shown is first.part("frame"));
    assert(shown.color == 1 && shown.size == 3 && shown.content.color == 30);
    assert(shown.content.plain == 7);
    assert(shown.content.inside.items == [first.part("left"), first.part("right")]);
    assert(first.part("left").on && first.part!Knob("right") !is null);
    assert(first.part("middle") is null);

    assert(shown.valueOrigin(Box.colorProperty) == ValueOrigin.template_);
    assert(shown.templateOwner is first && shown.content.templateOwner is first);

    auto other = cast(Case) second.parts.top;
    assert(other !is shown && other.templateOwner is second && other.content.color == 0);

    // The values follow the control, each its own.
    first.color = 4;
    first.size = 5;
    assert(shown.content.color == 40 && shown.size == 6);
    assert(other.content.color == 0);

    // What the program assigns to a part is stronger than the template.
    shown.color = 9;
    assert(shown.color == 9);
    shown.clearValue(Box.colorProperty);
    assert(shown.color == 1);

    // Parts that are not in use any more are left as they are.
    first.parts.drop();
    first.color = 5;
    first.parts = null;
    assert(shown.templateOwner is null);
    shown.on = true;
    assert(shown.color == 1);
}

unittest
{
    // States look at the control and at the parts, and change the parts.  The
    // last one that is on counts, for each property of each part by itself.
    auto look = new TemplateFor!Knob;
    auto frame = look.add!Case("frame");
    auto thumb = frame.add!Knob("thumb");
    frame.color = 1;
    thumb.color = b => b.color;

    auto on = look.when(b => b.on);
    on[frame].color = 2;
    on[thumb].color = 20;
    on[thumb].size = b => b.size * 2;

    look.when(b => b[thumb].on)[frame].color = 3;
    look.when(b => b.on && b[thumb].on && b[frame][Box.sizeProperty].get!float > 1)[thumb].color = 30;

    auto knob = new Knob;
    knob.color = 5;
    knob.size = 4;
    knob.use(look);

    auto shown = knob.part("frame");
    auto moved = knob.part("thumb");
    assert(shown.color == 1 && moved.color == 5);

    knob.on = true;
    assert(shown.color == 2 && moved.color == 20 && moved.size == 8);
    knob.size = 6;
    assert(moved.size == 12);

    moved.on = true;
    assert(shown.color == 3 && moved.color == 20);
    shown.size = 2;
    assert(moved.color == 30);

    knob.on = false;
    assert(shown.color == 3 && moved.color == 5);
    assert(moved.valueOrigin(Box.sizeProperty) == ValueOrigin.default_);
    moved.on = false;
    assert(shown.color == 1);

    // Another one has states of its own.
    auto second = new Knob;
    second.use(look);
    second.part("thumb").on = true;
    assert(second.part("frame").color == 3 && shown.color == 1);
}

unittest
{
    // What the user does with a part.  One that shows something of the control goes on
    // showing it, and the control decides; any other is changed by it.
    auto look = new TemplateFor!Knob;
    auto frame = look.add!Case("frame");
    auto thumb = frame.add!Knob("thumb");
    thumb.on = b => b.on;
    thumb.color = 1;
    look.when(b => b.on)[thumb].size = b => b.size;

    auto knob = new Knob;
    knob.size = 4;
    knob.use(look);
    auto part = knob.part("thumb");

    part.offerValue(Box.onProperty, Value(true));
    assert(!part.on && !part.hasLocalValue(Box.onProperty));
    knob.on = true;
    assert(part.on);

    part.offerValue(Box.colorProperty, Value(2));
    assert(part.color == 2);

    // With a state it depends on whether that is on.
    part.offerValue(Box.sizeProperty, Value(9f));
    assert(part.size == 4);
    knob.on = false;
    part.offerValue(Box.sizeProperty, Value(9f));
    assert(part.size == 9);
}

unittest
{
    // A part can have a style, and be a control with a template itself.  Each
    // template sets its own parts.
    auto inner = new TemplateFor!Knob;
    inner.add!Box("inner").color = b => b.color + 1;

    auto style = new StyleFor!Knob;
    style.size = 3;

    auto outer = new TemplateFor!Knob;
    auto part = outer.add!Knob("knob", (Knob knob) { knob.use(inner); });
    part.style = style;
    part.color = b => b.color * 2;
    outer.when(b => b.on)[part].color = 100;

    auto knob = new Knob;
    knob.color = 4;
    knob.use(outer);

    auto middle = knob.part("knob");
    assert(middle.size == 3 && middle.color == 8 && middle.part("inner").color == 9);
    knob.on = true;
    assert(middle.color == 100 && middle.part("inner").color == 101);
}

unittest
{
    // What is wrong is refused where it is written.
    auto look = new TemplateFor!Knob;
    auto top = look.add!Case("top");

    assertThrown(look.add!Box("second"));
    assertThrown(top.add!Box("top"));
    assertThrown(top.set(Box.colorProperty, Value("red")));

    auto elsewhere = new TemplateFor!Knob;
    auto stranger = elsewhere.add!Case("top");
    assertThrown(look.when(b => b.on)[stranger].color = 1);

    // By the build, as far as it can tell.
    static assert(!__traits(compiles, top.colour = 1));
    static assert(!__traits(compiles, top.color = "red"));
    static assert(!__traits(compiles, top.color = b => b.colour));
    static assert(!__traits(compiles, look.color = 1));
    static assert(!__traits(compiles, look.when(b => b.on).color = 1));
    static assert(!__traits(compiles, (new TemplateFor!Knob).add!Solid.add!Box));

    // In use it stays as it is, with everything that belongs to it.
    auto state = look.when(b => b.on);
    (new Knob).use(look);
    assertThrown(top.color = 1);
    assertThrown(top.add!Box);
    assertThrown(look.when(b => b.on));
    assertThrown(state[top].color = 1);
}

unittest
{
    // Without the names: what a loader of templates would do.
    static final class PlainPart : Part
    {
        this(TypeInfo_Class target) { super(target); }
    }

    auto look = new Template(typeid(Knob));
    auto frame = new PlainPart(typeid(Case));
    auto inside = new PlainPart(typeid(Box));

    look.add(frame, null, "frame", () => new Case, null);
    look.add(inside, frame, null, () => new Box, (StyledElement parent, StyledElement child) {
        (cast(Case) parent).content = cast(Box) child;
    });

    frame.set(Box.colorProperty, (ref Subject s) => s.get(Box.colorProperty));
    auto state = look.when((ref Subject s) => s.get(Box.onProperty, inside.index).get!bool);
    state[frame].set(Box.colorProperty, Value(8));

    auto knob = new Knob;
    knob.color = 6;
    knob.use(look);

    auto shown = cast(Case) knob.parts.top;
    assert(shown.color == 6);
    shown.content.on = true;
    assert(shown.color == 8);
}

unittest
{
    // A part can go into any property of the one it is in.  What is to be done
    // with the element is done for each of them, however late it is said.
    auto look = new TemplateFor!Knob;

    auto frame = look.add!Case("frame", (Case made) { made.plain = 1; });
    auto first = frame.add!(Box, "inside")("first");
    auto second = frame.add!(Box, "inside")((Box made) { made.plain = 5; });
    auto middle = frame.add!Knob("middle");
    frame.prepare((Case made) { made.plain = made.plain * 10 + 2; });
    first.color = b => b.color;

    @shareable static class Tint : StyledElement { }
    static class Shade : Tint { }
    static assert(look.owns!Box && !look.owns!Boxes && !frame.owns!Shade);
    static assert(is(typeof(frame).Described == Case));
    static assert(!__traits(compiles, frame.add!(Box, "outside")));

    auto knob = new Knob;
    knob.color = 3;
    knob.use(look);

    auto made = knob.part!Case("frame");
    assert(made.plain == 12 && made.content is knob.part("middle"));
    assert(made.inside.items.length == 2 && made.inside.items[0] is knob.part("first"));
    assert(made.inside.items[0].color == 3 && made.inside.items[1].plain == 5);

    assertThrown(frame.prepare((Case made) { }), "it is in use");
}

unittest
{
    // Paths, from the control and from a part of it, and an attached property.
    auto look = new TemplateFor!Knob;
    auto frame = look.add!Case("frame");
    auto inner = frame.add!Box("inner");
    frame.color = b => b.follow!"model.count";
    inner.color = b => b[frame].follow!"color";
    inner.set(Box.sizeProperty, b => Value(b.size + 1));
    look.when(b => b.follow!"model.isOn")[inner].on = true;

    auto knob = new Knob;
    knob.size = 2;
    knob.use(look);

    auto part = knob.part("inner");
    assert(part.color == 0 && part.size == 3 && !part.on);

    auto model = new Model;
    knob.model = model;
    model.count = 7;
    model.isOn = true;
    assert(part.color == 7 && part.on);

    // Without the template nobody is listening any more.
    assert(model.heard == 2);
    knob.parts.drop();
    assert(model.heard == 0);
}
