module cherry.ui.style;

/*
 * Nothing of cherry.ui is imported here, and nothing may be.  A style is a
 * description: it knows properties and values, and neither the tree nor the
 * controls it ends up on.  styledelement.d, which everything in cherry.ui sits
 * on, imports this module, so an import back would close a cycle.
 */

import cherry.core.binding : announcesAny, firstOfPath, Links, Trail;
import cherry.core.containers.collection;
import cherry.core.obj;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.threading : DispatcherObject;
import cherry.core.value;

/**
 * What a condition or a value is worked out from: a control, and in a template
 * the parts it was built of as well.
 *
 * Whatever is read through it is noted down, because that is what has to be
 * watched.  One list serves all the controls of a style, so what one of them was
 * asked for the others are watched for too, which costs them a second look now
 * and then and never an answer.
 */
struct Subject
{
    /// Reads a property of the control, or of the part with this number.
    Value get(immutable(Property) property, size_t part = 0)
    {
        note(property, part);
        return _styling.objectAt(part).getValue(property);
    }

   /**
    * Reads on from the value of a property, along a path into the object it is.
    *
    * What announces its changes there is listened to, for this one control; see
    * Trail.  If the path leads through an object that is not there, whatever is
    * being worked out counts for nothing: a condition does not hold, and a
    * property is without the value.
    *
    * As long as the control has the style, the objects that it listens to keep it
    * in memory.
    */
    auto follow(string path, Owner)(Owner owner)
    {
        static if (announcesAny!(Owner, path))
            if (_trail.links is null)
                _trail.links = _styling.linksOf(_whose);

        return _trail.follow!path(owner);
    }

    /// ditto, for what a class has declared; see Trail.followOf.
    auto followOf(DeclaredBy, string name, Owner)(Owner owner)
    {
        return _trail.followOf!(DeclaredBy, name)(owner);
    }

private:
    void note(immutable(Property) property, size_t part)
    {
        _own.add(part, property.id);
        _all.add(part, property.id);
    }

    Styling _styling;

    // The one condition or value: a Switch or a Setter.
    Object  _whose;

    // What it has read, and what everything in the style has.
    Reads*  _own;
    Reads*  _all;

    // The way out of the control.
    Trail   _trail;
}

/// Whether a state is on.
alias Condition = bool delegate(ref Subject subject);

/// Works out a value.
alias Expression = Value delegate(ref Subject subject);

/// The properties something was worked out from, and whose they are.
private struct Reads
{
    void add(size_t part, uint property)
    {
        if (!has(part, property))
            _entries ~= Entry(cast(uint) part, property);
    }

    bool has(size_t part, uint property) const pure nothrow @nogc
    {
        foreach (ref known; _entries)
            if (known.property == property && known.part == part)
                return true;

        return false;
    }

private:
    static struct Entry
    {
        uint part;
        uint property;
    }

    Entry[] _entries;
}

/**
 * A control as the conditions and values of a style see it.
 *
 * It has the properties of the control and nothing else, and it notes down each
 * one that is read.  Whatever is not a property cannot be asked for, because
 * nobody would tell the style when it changes: that is an error of the build
 * and not a button that stays the wrong colour.
 *
 * What a property holds comes back as it is.  Of `b.content` the style learns
 * when the button gets other content, not when something inside of it changes.
 * If it is to know that too, the whole path has to be named:
 * `b.follow!"content.title"`.
 */
struct Watched(T)
{
    /// Reads a property by the name of its accessor.
    @property auto opDispatch(string name)()
    if (isPropertyOf!(T, name))
    {
        _subject.note(propertyOf!(T, name), _part);
        return __traits(getMember, _object, name);
    }

    /// Reads along a path that starts with a property of the control, and has
    /// every link of it listened to; see Subject.follow.
    auto follow(string path)()
    if (isPropertyOf!(T, firstOfPath(path)))
    {
        enum name = firstOfPath(path);

        static if (name.length == path.length)
            return opDispatch!name;
        else
            return _subject.follow!(path[name.length + 1 .. $])(opDispatch!name);
    }

    /// Reads what a class has declared from the object at the end of the path that
    /// keeps it: `followOf!("palette", Rating, "star")`.
    auto followOf(string path, DeclaredBy, string name)()
    if (isPropertyOf!(T, firstOfPath(path)))
    {
        return _subject.followOf!(DeclaredBy, name)(follow!path);
    }

    /// Reads any property, for those attached to the control by others.
    Value opIndex(immutable(Property) property)
    {
        return _subject.get(property, _part);
    }

    /// A part of the template, to read a property of that one.
    auto opIndex(P)(P part)
    if (is(P.PartType : CherryObject))
    {
        return Watched!(P.PartType)(*_subject, part.index);
    }

package:
    this(ref Subject subject, size_t part = 0)
    {
        _object = cast(T) subject._styling.objectAt(part);
        _part = part;
        _subject = &subject;
    }

private:
    T        _object;
    size_t   _part;
    Subject* _subject;
}

/**
 * What a style and a state have in common: a list of properties and what each
 * of them is to be.
 *
 * It can be changed until the first control uses it.  From then on it is shared
 * and stays as it is, and a change means making another one.
 *
 * What it gives is one for all the controls, so a brush or anything else that can be
 * frozen is frozen as soon as it is given to it.
 */
abstract class SetterList : DispatcherObject
{
    /// The class it is for; what is derived from that class can have it as well.
    final @property TypeInfo_Class target() pure nothrow @nogc
    {
        return _target;
    }

   /**
    * Says what a property is to be.  Said again, it replaces what was said
    * before.
    *
    * The value goes through the checks of an assignment right here, so a wrong
    * one is reported by whoever wrote it and not by some button later on.
    */
    final void set(immutable(Property) property, Value value)
    in {
        assert(property !is null);
    }
    do {
        verifyOpen(property);

        if (!property.accepts(value))
            throw new Exception("A value of type " ~ value.typeinfo.toString()
                ~ " cannot be given to property '" ~ property.name ~ "' of type "
                ~ property.type.toString() ~ ".");

        value = value.convertedTo(property.type);

        if (auto validate = property.onValidateValue)
            if (!validate(value))
                throw new Exception("The value given to property '" ~ property.name
                    ~ "' failed validation.");

        freezeIn(value);
        put(new Setter(property, value, null));
    }

   /**
    * The same with a value that depends on the control.  It is worked out for
    * each of them, and again whenever something it was worked out from changes.
    */
    final void set(immutable(Property) property, Expression expression)
    in {
        assert(property !is null);
        assert(expression !is null);
    }
    do {
        verifyOpen(property);
        put(new Setter(property, Value.init, expression));
    }

protected:
    this(TypeInfo_Class target)
    in {
        assert(target !is null);
    }
    do {
        _target = target;
    }

   /**
    * Whether what this is for can be given a style here.  Not when this is part
    * of a style itself: it would be asked to take itself off in the middle of
    * being put on.
    */
    @property bool maySetStyle() const
    {
        return false;
    }

    final void verifyOpen()
    {
        verifyAccess();

        if (_inUse)
            throw new Exception("A style or template cannot be changed once a control uses it.");
    }

private:
    void verifyOpen(immutable(Property) property)
    {
        verifyOpen();

        if (property.isReadOnly)
            throw new Exception("Property '" ~ property.name
                ~ "' is read-only and cannot be set by a style or template.");

        if (!maySetStyle && property.type.isSameUnqualifiedType(getRtti!Style()))
            throw new Exception("A style cannot set the style of a control.");
    }

    void put(Setter setter)
    {
        foreach (ref known; _setters)
        {
            if (known.property is setter.property)
            {
                known = setter;
                return;
            }
        }

        _setters ~= setter;
    }

    TypeInfo_Class _target;

package:
    Setter[] _setters;
    bool     _inUse;
}

/**
 * What changes about a control for as long as a condition holds: the mouse is
 * over it, it is pressed, it is disabled.
 *
 * ---
 * auto hot = button.when(b => b.isMouseOver);
 * hot.background = lighter;
 * hot.borderBrush = blue;
 * ---
 *
 * Where several states that are on give the same property a value, the last one
 * of them does.  So they are written from the weakest to the strongest: under
 * the mouse, then pressed, then disabled.  Once none of them is on, the
 * property is what the style says without them, and if it says nothing, what it
 * would be without the style.
 *
 * WPF has five kinds of trigger for this, with places of their own in the order
 * of value sources.  A state gives its values as the style it is in, and its
 * condition is any expression.
 */
class State : SetterList
{
    this(TypeInfo_Class target, Condition condition)
    in {
        assert(condition !is null);
    }
    do {
        super(target);
        _switch = new Switch(condition);
    }

private:
    Switch _switch;
}

/**
 * What the controls of a class look like: values for their properties, and
 * states that change them.
 *
 * ---
 * auto button = new StyleFor!Button;
 * button.background = white;
 * button.padding = Thickness(12, 4);
 * button.when(b => b.isPressed).background = grey;
 *
 * window.styles.add(button);
 * ---
 *
 * What the program assigns to a control is stronger than its style, and the
 * style is there again once the program clears it.  Nothing is written over
 * anything; see ValueOrigin.
 *
 * One style serves any number of controls and knows none of them.  It does not
 * keep them in memory, and it cannot be changed under their feet: to restyle a
 * window is to give it another style.
 *
 * This class works with properties and values.  StyleFor is the same with the
 * names and types of one class of controls, which is how a style is written in
 * a program.
 */
class Style : SetterList
{
    /// Markup goes by this: from `Style { target: Button }` to the class.
    alias For = StyleFor;

   /**
    * Params:
    *   target = the class of controls it is for
    *   basedOn = a style to start out from, for the same class or one above it
    *
    * Where this style gives a property a value, everything the other one had
    * about that property is gone, its states included: a blue button based on a
    * grey one does not turn light grey under the mouse.  States of this style
    * that come without such a value are added to what the other one has.
    */
    this(TypeInfo_Class target, Style basedOn = null)
    {
        super(target);

        if (basedOn !is null && !basedOn.target.isBaseOf(target))
            throw new Exception("A style for " ~ target.name
                ~ " cannot be based on one for " ~ basedOn.target.name ~ ".");

        _basedOn = basedOn;
    }

    /// ditto
    final @property Style basedOn() pure nothrow @nogc
    {
        return _basedOn;
    }

    /// Adds a state, after and therefore above those that are there.
    final void add(State state)
    in {
        assert(state !is null);
    }
    do {
        verifyOpen();

        if (!state.target.isBaseOf(target))
            throw new Exception("A style for " ~ target.name
                ~ " cannot have a state for " ~ state.target.name ~ ".");

        _states ~= state;
    }

    /// Adds a new state with this condition and returns it to be filled in.
    final State when(Condition condition)
    {
        auto state = new State(target, condition);
        add(state);
        return state;
    }

private:
   /*
    * What it all comes to, with the styles it is based on counted in.  Worked
    * out for the first control and used for all of them.
    */
    Rules rules()
    {
        verifyAccess();

        if (_rules !is null)
            return _rules;

        auto rules = new Rules(this, "style for " ~ target.name,
                               _basedOn is null ? null : _basedOn.rules);

        foreach (setter; _setters)
            rules.replace(0, setter);

        foreach (state; _states)
        {
            foreach (setter; state._setters)
                rules.add(0, setter, state._switch);

            state._inUse = true;
        }

        rules.finish();

        _inUse = true;
        return _rules = rules;
    }

    Style   _basedOn;
    State[] _states;
    Rules   _rules;
}

/// Whether an object of this class can be in one place only, as everything with a
/// parent can.  A brush has none, and is the value of many properties at a time.
enum isOwned(T) = __traits(hasMember, T, "logicalParent");

/**
 * A style written with the names of a class of controls.
 *
 * Every property of the class can be assigned here as it is on the control, and
 * the build checks both the name and the type.  Instead of a value it takes a
 * function that works one out from the control:
 *
 * ---
 * auto button = new StyleFor!Button;
 * button.cornerRadius = 4;
 * button.borderBrush = b => b.foreground;
 * button.when(b => b.isPressed && b.isMouseOver).background = grey;
 * ---
 *
 * A property of another class that is attached to this one goes through `set`.
 */
class StyleFor(T : CherryObject) : Style
{
    this(Style basedOn = null)
    {
        super(typeid(T), basedOn);
    }

    /// Adds a state and returns it to be filled in.
    final StateFor!T when(bool delegate(Watched!T) condition)
    {
        auto state = new StateFor!T(condition);
        add(state);
        return state;
    }

    mixin NamedSetters!(T, T);
}

/// ditto
class StateFor(T : CherryObject) : State
{
    this(bool delegate(Watched!T) condition)
    in {
        assert(condition !is null);
    }
    do {
        super(typeid(T), (ref Subject subject) => condition(Watched!T(subject)));
    }

    mixin NamedSetters!(T, T);
}

/*
 * The assignments StyleFor and StateFor have in place of properties: those of a
 * T, with values that may be worked out from a control.
 */
package mixin template NamedSetters(T, Control)
{
    /// The class whose properties are named here.
    alias Described = T;

    /// Whether an object of this class cannot be a value here, as there is only
    /// one of it and any number of controls.
    enum owns(C) = isOwned!C;

   /**
    * For a property that is attached to a T by another class, and has no name
    * here.
    *
    * These two hide the one that takes an Expression: with a function to choose
    * by, the compiler would not know which of them is meant.
    */
    void set(V : Value)(immutable(Property) property, V value)
    {
        SetterList.set(property, value);
    }

    /// ditto
    final void set(immutable(Property) property, Value delegate(Watched!Control) expression)
    {
        SetterList.set(property, (ref Subject subject) => expression(Watched!Control(subject)));
    }

    @property void opDispatch(string name)(PropertyTypeOf!(T, name) value)
    if (isSettableOf!(T, name))
    {
        set(propertyOf!(T, name), valueOf(value));
    }

    @property void opDispatch(string name)(PropertyTypeOf!(T, name) delegate(Watched!Control) expression)
    if (isSettableOf!(T, name))
    {
        SetterList.set(propertyOf!(T, name),
                       (ref Subject subject) => valueOf(expression(Watched!Control(subject))));
    }

    /// ditto, for a property that takes anything at all
    @property void opDispatch(string name, V)(V value)
    if (isSettableOf!(T, name) && is(PropertyTypeOf!(T, name) == Value) && !is(V == Value)
        && !is(V == delegate))
    {
        set(propertyOf!(T, name), Value(value));
    }

    /// ditto
    @property void opDispatch(string name, V)(V delegate(Watched!Control) expression)
    if (isSettableOf!(T, name) && is(PropertyTypeOf!(T, name) == Value) && !is(V == Value))
    {
        SetterList.set(propertyOf!(T, name),
                       (ref Subject subject) => Value(expression(Watched!Control(subject))));
    }
}

/// A value of any type as a Value, which it may be already.
package Value valueOf(T)(T value)
{
    static if (is(T == Value))
        return value;
    else
        return Value(value);
}

/// One property and what it is to be: a value, or how to work one out.
package final class Setter
{
    this(immutable(Property) property, Value value, Expression expression)
    {
        this.property = property;
        this.value = value;
        this.expression = expression;
    }

    immutable(Property) property;
    Value               value;
    Expression          expression;
    Reads               reads;
}

/// The condition of a state, and what it has read.
package final class Switch
{
    this(Condition condition)
    {
        this.condition = condition;
    }

    Condition condition;

private:
    Reads reads;
}

/*
 * A style turned round: for each property everything that may give it a value,
 * weakest first.  At most the first of them comes without a state.
 *
 * The properties are those of several objects.  Number 0 is the control, and a
 * style has no more than that; in a template the parts are numbered from 1.
 */
package final class Rules
{
   /*
    * Params:
    *   source = whose rules they are
    *   name = the same in words, for messages
    *   base = other rules to start out from, or null
    */
    this(DispatcherObject source, string name, Rules base = null)
    {
        this.source = source;
        this.name = name;

        if (base !is null)
            foreach (track; base.tracks)
                tracks ~= new Track(track.part, track.property, track.choices.dup);
    }

    void replace(size_t part, Setter setter)
    {
        trackOf(part, setter.property).choices = [Choice(setter)];
    }

    void add(size_t part, Setter setter, Switch state)
    {
        trackOf(part, setter.property).choices ~= Choice(setter, state);
    }

    /// Gathers the states that are still needed, and numbers them.
    void finish()
    {
        states = null;

        foreach (track; tracks)
        {
            foreach (ref choice; track.choices)
            {
                if (choice.state is null)
                    continue;

                choice.number = 0;
                while (choice.number < states.length && states[choice.number] !is choice.state)
                    ++choice.number;

                if (choice.number == states.length)
                    states ~= choice.state;
            }
        }
    }

    DispatcherObject source;
    string           name;

private:
    Track trackOf(size_t part, immutable(Property) property)
    {
        foreach (track; tracks)
            if (track.property is property && track.part == part)
                return track;

        tracks ~= new Track(part, property, null);
        return tracks[$ - 1];
    }

    Track[]  tracks;
    Switch[] states;

    /// Everything that any of the conditions and values has read.
    Reads    reads;
}

/// ditto
private final class Track
{
    this(size_t part, immutable(Property) property, Choice[] choices)
    {
        this.part = part;
        this.property = property;
        this.choices = choices;
    }

    size_t              part;
    immutable(Property) property;
    Choice[]            choices;
}

/// ditto
private struct Choice
{
    Setter setter;
    Switch state;

    /// The place of the state in Rules.states.
    size_t number;
}

/**
 * A style at work on one control, or a template on one control and its parts:
 * which of the states are on, and which of the values are in effect because of
 * that.
 *
 * All there is per control.  It is the control that keeps it and calls it, and
 * nothing is subscribed to anything, so a control that is dropped is gone.  Only
 * a path that leads out of the control needs subscriptions; see Subject.follow.
 */
package final class Styling
{
   /**
    * Params:
    *   control = whose properties it looks at, and in a style sets
    *   origin = on whose behalf, which nothing else on the same object may use
    *   parts = what a template has built, whose properties it sets
    */
    this(CherryObject control, ValueOrigin origin, CherryObject[] parts = null)
    {
        _control = control;
        _origin = origin;
        _parts = parts;
    }

    /// The control, or a part by its number, the first being 1.
    CherryObject objectAt(size_t part) pure nothrow @nogc
    {
        return part == 0 ? _control : _parts[part - 1];
    }

    /// The style at work, or null.
    @property Style style()
    {
        return _rules is null ? null : cast(Style) _rules.source;
    }

   /**
    * Puts another style in place of this one, or none.
    *
    * A property that both of them set goes from one value to the other, and is
    * not seen without either in between.
    */
    void change(Style style)
    {
        apply(style is null ? null : style.rules);
    }

    /// The same with the rules of whatever it is, or with none.
    void apply(Rules rules)
    {
        auto on = new bool[](rules is null ? 0 : rules.states.length);

        foreach (i, ref isOn; on)
            isOn = isTrue(rules, rules.states[i]);

        // Nothing has been touched up to here.
        auto former = _rules;
        auto held = _chosen;

        _rules = rules;
        _on = on;
        _chosen = new int[](rules is null ? 0 : rules.tracks.length);
        _chosen[] = nothing;

        if (rules !is null)
            settle(rules, (Setter setter) => false);

        // Goes by the style there is now: a handler may have changed it again,
        // and has then cleared away what this one had given, not what the one
        // before it had.
        if (former !is null)
            foreach (i, track; former.tracks)
                if (held[i] != nothing && !gives(track))
                    objectAt(track.part).clearValue(track.property, _origin);

        releaseOutside(false);
    }

    /// To be called when the values may stay as they are and nobody will ask for
    /// new ones.
    void release()
    {
        releaseOutside(true);
    }

   /**
    * To be called when a property of the control has changed, or one of the part
    * with this number, before anybody else hears of it.
    */
    void propertyChanged(immutable(Property) property, size_t part = 0)
    {
        if (_rules is null || !_rules.reads.has(part, property.id))
            return;

        update((Object whose, ref Reads reads) => reads.has(part, property.id),
               "by way of property '" ~ property.name ~ "'");
    }

private:
    /// In place of a choice: no state that is on has a value for the property.
    enum nothing = -1;

    /// More changes inside of one another than any sensible style comes to.
    enum deepest = 50;

   /*
    * Looks again at every condition and value that this is true of: that it was
    * worked out from something that has changed.
    */
    void update(scope bool delegate(Object whose, ref Reads reads) isOutdated, lazy string how)
    {
        // States can switch each other on and off for ever: wide makes narrow,
        // and narrow makes wide.
        if (_depth == deepest)
            throw new Exception("The states of the " ~ _rules.name
                ~ " keep changing each other, " ~ how ~ ".");

        ++_depth;
        scope (exit) --_depth;

        auto rules = _rules;

        foreach (i, state; rules.states)
            if (isOutdated(state, state.reads))
                _on[i] = isTrue(rules, state);

        settle(rules, (Setter setter) => isOutdated(setter, setter.reads));
    }

    bool isTrue(Rules rules, Switch state)
    {
        auto subject = Subject(this, state, &state.reads, &rules.reads);

        startReading(state);
        immutable result = state.condition(subject);
        finishReading(state);

        return result && !subject._trail.isBroken;
    }

    /// False if there is no value at the moment.
    bool findValue(Rules rules, Setter setter, out Value value)
    {
        if (setter.expression is null)
        {
            value = Value(setter.value);
            return true;
        }

        auto subject = Subject(this, setter, &setter.reads, &rules.reads);

        startReading(setter);
        value = setter.expression(subject);
        finishReading(setter);

        return !subject._trail.isBroken;
    }

   /*
    * The objects outside of the control that something was worked out from, with
    * the subscriptions there.  Few styles have any, so there is no place kept for
    * them in the setters and states.
    */
    static final class Outside
    {
        this(Object whose, void delegate() changed)
        {
            this.whose = whose;
            links = Links(changed);
        }

        Object whose;
        Links  links;
    }

    Outside outsideOf(Object whose)
    {
        foreach (outside; _outside)
            if (outside.whose is whose)
                return outside;

        return null;
    }

    Links* linksOf(Object whose)
    {
        auto outside = outsideOf(whose);

        if (outside is null)
        {
            outside = new Outside(whose, { outsideChanged(whose); });
            _outside ~= outside;
        }

        return &outside.links;
    }

    void startReading(Object whose)
    {
        if (auto outside = outsideOf(whose))
            outside.links.start();
    }

    void finishReading(Object whose)
    {
        if (auto outside = outsideOf(whose))
            outside.links.finish();
    }

    void outsideChanged(Object whose)
    {
        if (_rules !is null)
            update((Object other, ref Reads reads) => other is whose,
                   "by way of something outside of the control");
    }

    /// Lets go of those that the style at work has no use for, or of all.
    void releaseOutside(bool all)
    {
        Outside[] kept;

        foreach (outside; _outside)
        {
            if (!all && isAtWork(outside.whose))
                kept ~= outside;
            else
                outside.links.release();
        }

        _outside = kept;
    }

    /// Whether the style at work has this setter or this state.
    bool isAtWork(Object whose)
    {
        if (_rules is null)
            return false;

        foreach (state; _rules.states)
            if (state is whose)
                return true;

        foreach (track; _rules.tracks)
            foreach (ref choice; track.choices)
                if (choice.setter is whose)
                    return true;

        return false;
    }

   /*
    * Gives every property the value it has now that the states are what they
    * are.  Only what changes is written, and what is outdated: a value may have
    * to be worked out anew although it is the same choice as before.
    *
    * Setting a property may come round to here again, by a state that depends on
    * it or a handler of the change.  The inner call then does everything there
    * is to do, and the outer one finds it done.
    */
    void settle(Rules rules, scope bool delegate(Setter) outdated)
    {
        foreach (i, track; rules.tracks)
        {
            immutable choice = choiceFor(track);

            if (choice == nothing)
            {
                if (_chosen[i] == nothing)
                    continue;

                _chosen[i] = nothing;
                objectAt(track.part).clearValue(track.property, _origin);
            }
            else
            {
                auto setter = track.choices[choice].setter;

                if (choice == _chosen[i] && !outdated(setter))
                    continue;

                Value value;
                immutable isThere = findValue(rules, setter, value);

                _chosen[i] = choice;

                if (isThere)
                    objectAt(track.part).setValue(track.property, _origin, value,
                                                  setter.expression !is null);
                else
                    objectAt(track.part).clearValue(track.property, _origin);
            }

            // Somebody has changed the style on that occasion.
            if (_rules !is rules)
                return;
        }
    }

    /// The strongest value there is for a property, as an index into the track.
    int choiceFor(Track track)
    {
        foreach_reverse (i, ref choice; track.choices)
            if (choice.state is null || _on[choice.number])
                return cast(int) i;

        return nothing;
    }

    /// Whether the property has a value from the style at work.
    bool gives(Track wanted)
    {
        if (_rules !is null)
            foreach (i, track; _rules.tracks)
                if (track.property is wanted.property && track.part == wanted.part)
                    return _chosen[i] != nothing;

        return false;
    }

    CherryObject   _control;
    CherryObject[] _parts;
    ValueOrigin    _origin;
    Rules          _rules;

    // Which states are on, and by which of its choices every property has its
    // value.
    bool[]       _on;
    int[]        _chosen;
    uint         _depth;

    Outside[]    _outside;
}

/**
 * The styles an element has for everything inside of it, or a theme for whatever
 * goes by it, each for the controls of its class and of the classes derived from
 * that.
 *
 * A control takes the one for its own class if there is one, and otherwise the
 * nearest class above.  Of two for the same class the later one counts.
 *
 * They can be added and taken out at any time, and the controls follow.
 */
final class Styles : Collection!Style
{
   /*
    * Made by the element or the theme it belongs to.
    *
    * Params:
    *   changed = called after every change, unless it is null
    *   changing = called before one, and throws if there is to be none
    */
    package this(void delegate() changed, void delegate() changing = null)
    {
        _changed = changed;
        _changing = changing;
    }

    /// The style for a control of this class, or null.
    Style find(TypeInfo_Class type)
    {
        for (auto c = type; c !is null; c = c.base)
            foreach_reverse (style; _list)
                if (style.target is c)
                    return style;

        return null;
    }

protected:
    override void validateValue(Value v)
    {
        super.validateValue(v);

        if (v.get!Style is null)
            throw new Exception("A null style cannot be added");

        if (_changing !is null)
            _changing();
    }

    override void notify(OperationKind kind, size_t index, size_t newIndex, size_t count,
                         Value oldValue = Value.init, Value[] removedItems = null)
    {
        if (kind == OperationKind.beforeRemove && _changing !is null)
            _changing();

        // Asked by every control that comes into the window, so kept ready.
        if (kind != OperationKind.beforeRemove)
        {
            _list.length = 0;
            foreach (ref item; _container)
                _list ~= item.get!Style;
        }

        super.notify(kind, index, newIndex, count, oldValue, removedItems);

        if (kind != OperationKind.beforeRemove && _changed !is null)
            _changed();
    }

private:
    void delegate() _changed, _changing;
    Style[]         _list;
}

version (unittest)
{
    import std.exception : assertThrown, collectExceptionMsg;
    import cherry.core.binding : Bindable;

    /// Something a lamp has that changes by itself.
    private final class Shade
    {
        mixin Bindable!(int,  "tint",
                        bool, "torn");

        this(int tint) { _tint = tint; }

        int thickness;

        @property size_t heard() const
        {
            return _onTintChanged.delegates.length + _onTornChanged.delegates.length;
        }
    }

    /// Something to style, with nothing around it.
    private class Lamp : CherryObject
    {
        shared static this()
        {
            PropertyMetadata number;
            number.defaultValue = Value(0);
            PropertyMetadata flag;
            flag.defaultValue = Value(false);

            powerProperty = Property.register("power", getRtti!int(), getRtti!Lamp(), number,
                                              (const(Value) v) => v.get!int >= 0);
            colorProperty = Property.register("color", getRtti!int(), getRtti!Lamp(), number);
            sizeProperty = Property.register("size", getRtti!float(), getRtti!Lamp());
            onProperty = Property.register("on", getRtti!bool(), getRtti!Lamp(), flag);
            hotProperty = Property.register("hot", getRtti!bool(), getRtti!Lamp(), flag);
            brokenKey = Property.registerReadOnly("broken", getRtti!bool(), getRtti!Lamp(), flag);
            shadeProperty = Property.register("shade", getRtti!Shade(), getRtti!Lamp());
        }

        static immutable(Property) powerProperty, colorProperty, sizeProperty;
        static immutable(Property) onProperty, hotProperty, shadeProperty;
        static immutable(ReadOnlyPropertyKey) brokenKey;
        static @property immutable(Property) brokenProperty() { return brokenKey.property; }

        this(ValueOrigin origin = ValueOrigin.style)
        {
            styling = new Styling(this, origin);
            this.onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                                       const(Value) oldValue, const(Value) newValue) {
                if (property is colorProperty)
                    colors ~= newValue.get!int;
            };
        }

        @property int power() const { return getValue(powerProperty).get!int; }
        @property void power(int value) { setValue(powerProperty, Value(value)); }
        @property int color() const { return getValue(colorProperty).get!int; }
        @property void color(int value) { setValue(colorProperty, Value(value)); }
        @property float size() const { return getValue(sizeProperty).get!float; }
        @property void size(float value) { setValue(sizeProperty, Value(value)); }
        @property bool on() const { return getValue(onProperty).get!bool; }
        @property void on(bool value) { setValue(onProperty, Value(value)); }
        @property bool hot() const { return getValue(hotProperty).get!bool; }
        @property void hot(bool value) { setValue(hotProperty, Value(value)); }
        @property bool broken() const { return getValue(brokenProperty).get!bool; }
        @property Shade shade() const { return getValue(shadeProperty).get!Shade; }
        @property void shade(Shade value) { setValue(shadeProperty, Value(value)); }

        int plain;

        Styling styling;

        /// Every colour it has changed to.
        int[] colors;

        protected override void propertyChangedInternal(immutable(Property) property,
                                                        ref immutable(PropertyMetadata) metadata,
                                                        const(Value) oldValue,
                                                        const(Value) newValue)
        {
            super.propertyChangedInternal(property, metadata, oldValue, newValue);
            styling.propertyChanged(property);
        }
    }

    private final class DeskLamp : Lamp
    {
    }
}

unittest
{
    // Values, and who is stronger.  What was assigned stays, and what the style
    // gave is there again once that is cleared.
    auto style = new StyleFor!Lamp;
    style.color = 1;
    style.size = 5;

    auto lamp = new Lamp;
    lamp.color = 7;
    lamp.styling.change(style);

    assert(lamp.color == 7 && lamp.size == 5);
    assert(lamp.valueOrigin(Lamp.sizeProperty) == ValueOrigin.style);

    lamp.clearValue(Lamp.colorProperty);
    assert(lamp.color == 1);

    lamp.styling.change(null);
    assert(lamp.color == 0 && lamp.valueOrigin(Lamp.sizeProperty) == ValueOrigin.default_);

    // The same on behalf of a theme, under a style of the control.
    auto themed = new Lamp(ValueOrigin.theme);
    themed.styling.change(style);
    assert(themed.valueOrigin(Lamp.colorProperty) == ValueOrigin.theme);
}

unittest
{
    // Of the states that are on the last one counts, for every property by
    // itself.  With none of them on it is what the style says without them, and
    // where it says nothing, what the lamp would have had anyway.
    auto style = new StyleFor!Lamp;
    style.color = 1;

    auto on = style.when(b => b.on);
    on.color = 2;
    on.power = 60;
    style.when(b => b.hot).color = 3;

    auto lamp = new Lamp;
    lamp.styling.change(style);
    assert(lamp.color == 1 && lamp.power == 0);

    lamp.hot = true;
    assert(lamp.color == 3 && lamp.power == 0);
    lamp.on = true;
    assert(lamp.color == 3 && lamp.power == 60, "the later one, although it came on first");
    lamp.hot = false;
    assert(lamp.color == 2);
    lamp.on = false;
    assert(lamp.color == 1 && lamp.power == 0);
    assert(lamp.valueOrigin(Lamp.powerProperty) == ValueOrigin.default_);

    // From value to value, with nothing seen in between.
    assert(lamp.colors == [1, 3, 2, 1]);

    // A state that is on from the start.
    auto lit = new Lamp;
    lit.on = true;
    lit.styling.change(style);
    assert(lit.colors == [2]);
}

unittest
{
    // A condition is any expression, and it is watched for what it has read:
    // `hot` is not looked at until `on` is true.
    auto style = new StyleFor!Lamp;
    style.when(b => b.on && !b.hot).color = 4;
    style.when(b => b.power > 100).size = 9;

    auto first = new Lamp;
    first.styling.change(style);

    first.on = true;
    assert(first.color == 4);
    first.hot = true;
    assert(first.color == 0);
    first.hot = false;
    assert(first.color == 4);

    // And so is another lamp with the same style.
    auto second = new Lamp;
    second.styling.change(style);
    second.hot = true;
    second.on = true;
    assert(second.color == 0);
    second.hot = false;
    assert(second.color == 4 && first.color == 4);

    second.power = 150;
    assert(second.size == 9 && !(first.size == 9));
}

unittest
{
    // A value that is worked out follows what it was worked out from, in a state
    // while the state is on and otherwise when it comes on.
    auto style = new StyleFor!Lamp;
    style.color = b => b.power * 2;
    style.when(b => b.on).color = b => b.power * 3;

    auto lamp = new Lamp;
    lamp.power = 5;
    lamp.styling.change(style);
    assert(lamp.color == 10);

    lamp.power = 6;
    assert(lamp.color == 12);
    lamp.on = true;
    assert(lamp.color == 18);
    lamp.power = 7;
    assert(lamp.color == 21);
    lamp.on = false;
    assert(lamp.color == 14);

    lamp.styling.change(null);
    lamp.power = 8;
    assert(lamp.color == 0);
}

unittest
{
    // Based on another one.  A property that is given a value here has nothing
    // of the other style any more, and the rest has all of it.
    auto base = new StyleFor!Lamp;
    base.color = 1;
    base.size = 10;
    base.when(b => b.hot).color = 2;
    base.when(b => b.hot).size = 20;

    auto derived = new StyleFor!DeskLamp(base);
    derived.color = 5;
    derived.when(b => b.on).size = 30;

    auto lamp = new DeskLamp;
    lamp.styling.change(derived);
    assert(lamp.color == 5 && lamp.size == 10);

    lamp.hot = true;
    assert(lamp.color == 5, "the state went with the value");
    assert(lamp.size == 20);
    lamp.on = true;
    assert(lamp.size == 30, "above the states that were there");
    lamp.on = false;
    assert(lamp.size == 20);

    // The other style is what it was.
    auto plain = new Lamp;
    plain.hot = true;
    plain.styling.change(base);
    assert(plain.color == 2 && plain.size == 20);
}

unittest
{
    // From one style to another a property goes straight to its new value, and
    // what only the first one had is taken back.
    auto first = new StyleFor!Lamp;
    first.color = 1;
    first.power = 40;
    auto second = new StyleFor!Lamp;
    second.color = 2;
    second.when(b => b.on).power = 60;

    auto lamp = new Lamp;
    lamp.styling.change(first);
    lamp.styling.change(second);
    assert(lamp.colors == [1, 2] && lamp.power == 0);

    lamp.on = true;
    assert(lamp.power == 60);
    lamp.styling.change(first);
    assert(lamp.power == 40);
}

unittest
{
    // A handler may take the style off again while it is being put on, and then
    // nothing of it is left.
    auto style = new StyleFor!Lamp;
    style.color = 1;
    style.power = 40;
    style.size = 5;

    auto other = new StyleFor!Lamp;
    other.size = 3;

    auto lamp = new Lamp;
    lamp.styling.change(other);
    lamp.onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                               const(Value) oldValue, const(Value) newValue) {
        if (property is Lamp.powerProperty && newValue.get!int == 40)
            lamp.styling.change(null);
    };

    lamp.styling.change(style);
    assert(lamp.styling.style is null);

    foreach (property; [Lamp.colorProperty, Lamp.powerProperty, Lamp.sizeProperty])
        assert(lamp.valueOrigin(property) == ValueOrigin.default_);
}

unittest
{
    // States that depend on what others of them set settle by themselves, and
    // those that never would are reported.
    auto chain = new StyleFor!Lamp;
    chain.when(b => b.on).power = 100;
    chain.when(b => b.power >= 100).color = 9;

    auto lamp = new Lamp;
    lamp.styling.change(chain);
    lamp.on = true;
    assert(lamp.power == 100 && lamp.color == 9);
    lamp.on = false;
    assert(lamp.power == 0 && lamp.color == 0);

    auto dizzy = new StyleFor!Lamp;
    dizzy.color = 1;
    dizzy.when(b => b.on && b.color == 1).color = 2;

    auto spinning = new Lamp;
    spinning.styling.change(dizzy);
    assertThrown(spinning.on = true);
}

unittest
{
    // What is wrong is refused where it is written.
    auto style = new StyleFor!Lamp;

    assertThrown(style.set(Lamp.colorProperty, Value("red")));
    assertThrown(style.set(Lamp.brokenProperty, Value(true)));
    assertThrown(style.power = -1);
    assertThrown(new StyleFor!Lamp(new StyleFor!DeskLamp));
    assertThrown(style.add(new StateFor!DeskLamp(b => b.on)));

    // By the build, as far as it can tell.
    static assert(!__traits(compiles, style.colour = 1));
    static assert(!__traits(compiles, style.color = "red"));
    static assert(!__traits(compiles, style.broken = true));
    static assert(!__traits(compiles, style.when(b => b.plain > 0)));

    // A number is kept as the property has it.
    style.set(Lamp.sizeProperty, Value(3));
    // Said twice, the second time counts.
    style.color = 1;
    style.color = 2;

    auto state = style.when(b => b.on);

    auto lamp = new Lamp;
    lamp.styling.change(style);
    assert(lamp.size == 3 && lamp.color == 2);

    // In use it stays as it is, with everything that belongs to it.
    assertThrown(style.color = 3);
    assertThrown(style.when(b => b.hot));
    assertThrown(state.color = 3);
}

unittest
{
    // Without the names: what a loader of styles would do.
    auto style = new Style(typeid(Lamp));
    style.set(Lamp.colorProperty, Value(1));
    style.set(Lamp.powerProperty, (ref Subject subject) => subject.get(Lamp.colorProperty));

    auto state = style.when((ref Subject subject) => subject.get(Lamp.onProperty).get!bool);
    state.set(Lamp.colorProperty, Value(2));

    // And a property that is not one of the class by its name.
    auto named = new StyleFor!Lamp;
    named.when(b => b[Lamp.onProperty].get!bool).color = 2;

    foreach (s; [style, named])
    {
        auto lamp = new Lamp;
        lamp.styling.change(s);
        lamp.on = true;
        assert(lamp.color == 2);
    }
}

unittest
{
    // What a template needs: rules for several objects at once, with conditions
    // that look at any of them.  The lamp is number 0, and what belongs to it
    // comes after.
    auto setter(immutable(Property) property, int value)
    {
        return new Setter(property, Value(value), null);
    }

    auto rules = new Rules(null, "test");

    rules.replace(1, new Setter(Lamp.colorProperty, Value.init,
                                (ref Subject s) => s.get(Lamp.colorProperty)));
    rules.replace(2, setter(Lamp.colorProperty, 5));
    rules.add(2, setter(Lamp.colorProperty, 6),
              new Switch((ref Subject s) => s.get(Lamp.onProperty, 1).get!bool));
    rules.finish();

    auto lamp = new Lamp;
    auto shade = new Lamp;
    auto bulb = new Lamp;
    auto styling = new Styling(lamp, ValueOrigin.template_, [shade, bulb]);

    lamp.color = 3;
    styling.apply(rules);
    assert(shade.color == 3 && bulb.color == 5);
    assert(shade.valueOrigin(Lamp.colorProperty) == ValueOrigin.template_);
    assert(lamp.valueOrigin(Lamp.colorProperty) == ValueOrigin.local);

    lamp.color = 4;
    styling.propertyChanged(Lamp.colorProperty);
    assert(shade.color == 4 && bulb.color == 5);

    // The same property of another one is not what the condition has read.
    bulb.on = true;
    styling.propertyChanged(Lamp.onProperty, 2);
    assert(bulb.color == 5);
    shade.on = true;
    styling.propertyChanged(Lamp.onProperty, 1);
    assert(bulb.color == 6);

    styling.apply(null);
    assert(shade.color == 0 && bulb.color == 0 && lamp.color == 4);
}

unittest
{
    // A path out of the control.  Each control listens to its own object there,
    // for as long as that is the one and the style is at work.
    auto style = new StyleFor!Lamp;
    style.color = l => l.follow!"shade.tint" + 1;
    style.when(l => l.follow!"shade.torn").size = 9;

    auto lamp = new Lamp, other = new Lamp;
    auto paper = new Shade(10), glass = new Shade(20);
    lamp.shade = paper;
    other.shade = glass;
    lamp.styling.change(style);
    other.styling.change(style);
    assert(lamp.color == 11 && other.color == 21);

    paper.tint = 12;
    paper.torn = true;
    assert(lamp.color == 13 && lamp.size == 9);
    assert(other.color == 21 && other.valueOrigin(Lamp.sizeProperty) == ValueOrigin.default_);

    lamp.shade = glass;
    assert(lamp.color == 21 && lamp.valueOrigin(Lamp.sizeProperty) == ValueOrigin.default_);
    assert(paper.heard == 0 && glass.heard == 4);

    // Without a shade there is no value, and no state.
    glass.torn = true;
    other.shade = null;
    assert(other.valueOrigin(Lamp.colorProperty) == ValueOrigin.default_);
    assert(other.valueOrigin(Lamp.sizeProperty) == ValueOrigin.default_);
    assert(lamp.size == 9 && glass.heard == 2);

    lamp.styling.change(null);
    assert(glass.heard == 0);
}

unittest
{
    // A style based on another has what that one listens to as well, but for what
    // it says itself.
    auto plain = new StyleFor!Lamp;
    plain.color = l => l.follow!"shade.tint";
    plain.when(l => l.follow!"shade.torn").size = 9;

    auto fancy = new StyleFor!Lamp(plain);
    fancy.color = 5;

    auto lamp = new Lamp;
    lamp.shade = new Shade(10);
    lamp.styling.change(plain);
    assert(lamp.shade.heard == 2);

    lamp.styling.change(fancy);
    assert(lamp.color == 5 && lamp.shade.heard == 1);

    lamp.shade.torn = true;
    assert(lamp.size == 9);
}

unittest
{
    // Where nothing announces anything there is nothing to listen to; it is read
    // again when the control gets another object.
    auto style = new StyleFor!Lamp;
    style.color = l => l.follow!"shade.thickness";

    auto lamp = new Lamp;
    lamp.shade = new Shade(1);
    lamp.shade.thickness = 3;
    lamp.styling.change(style);
    assert(lamp.color == 3 && lamp.styling._outside.length == 0);

    lamp.shade = null;
    assert(lamp.valueOrigin(Lamp.colorProperty) == ValueOrigin.default_);
}
