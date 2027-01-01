module cherry.core.obj;

import cherry.core.rtti;
import cherry.core.value;
import cherry.core.property;
import cherry.core.threading;
import cherry.core.multicast;

import core.atomic : atomicLoad, atomicOp;

/**
 * Where the value of a property comes from, weakest first.
 *
 * A property can be given a value by several of these at once, and the
 * strongest one is in effect.  The others keep theirs: a theme never overwrites
 * what the program assigned, and once the program clears its value the theme's
 * is simply there again.  Nothing is saved and put back.
 *
 * The first two are answers rather than places a value can be put.  The names
 * ending in an underscore are keywords in D without it.
 */
enum ValueOrigin : ubyte
{
    /// The default in the property's metadata.
    default_,

    /// Taken from an ancestor, for a property that inherits.
    inherited,

    /// The style a theme has for the control's class.
    theme,

    /// The style given to the control.
    style,

    /// The template the element is a part of.
    template_,

    /// Assigned by the program or in markup.
    local,

    /// An animation running on the property.
    animation
}

/**
 * What a bound property needs from whatever is driving it.
 *
 * Declared here rather than taken from cherry.core.binding, so that the object
 * layer does not import the binding layer: this module says what it requires
 * and stays ignorant of how a path is read or a source subscribed to.  It is
 * the same shape as Visual's enqueueRepaint hook, and for the same reason.
 */
interface PropertyBinding
{
    /// The source's value right now.  False if there is none, because the way to
    /// the source leads through an object that is not there.
    bool read(out Value value);

    /// Whether writes to the target travel back to the source.
    @property bool twoWay();

    /// On whose behalf it writes: a binding in a style stands where the style's
    /// plain value would.
    @property ValueOrigin origin();

    /// Sends a value to the source, or drops it when there is no way to one.
    /// Only ever called on a two-way binding.
    void writeBack(Value value);

    /// Unsubscribes from the source; the target is letting go.
    void release();
}

/**
 * Base class for every object that participates in the Cherry property system.
 *
 * Property values live in a sparse per-instance store keyed by property id, so
 * an object only pays for the properties it actually sets; everything else
 * resolves to the (optionally per-type overridden) default carried by the
 * property's metadata.  What a style, a template or an animation supplies lies
 * beside the assigned values, in a table only the objects that have any of
 * those pay for.  See ValueOrigin for which of them wins.
 *
 * Deriving from DispatcherObject binds every instance to the dispatcher of
 * the thread that created it, which is what makes the affinity checks below
 * meaningful.  Only a frozen object belongs to none; see Freezable.
 */
class CherryObject : DispatcherObject
{
   /**
    * Runtime type information for this instance: its own dynamic type if that
    * type has any, otherwise the nearest ancestor that does, and null when no
    * class in the chain has RTTI at all.  Used to resolve per-type metadata.
    *
    * The walk up matters.  RTTI exists only for types that asked for it, and
    * in practice that means types that registered a property; a class that
    * merely uses what it inherits registers none.  Looking up its own name
    * alone would find nothing, metadata would fall back to the property's
    * bare default, and every per-type override the base class registered --
    * change callbacks included -- would be silently skipped.
    */
    @property immutable(RttiClassType) rtti() const
    {
        for (TypeInfo_Class type = typeid(this); type !is null; type = type.base)
            if (auto found = rttiForName(type.name))
                return found;

        return null;
    }

   /**
    * Returns the effective value of a property: the strongest one the object
    * was given, whoever gave it; otherwise, for properties whose metadata sets
    * `inherits`, the nearest inherited value down the inheritance chain;
    * otherwise the metadata default.  Read-only properties compute their value
    * through the metadata callback.
    */
    Value getValue(immutable(Property) property) const
    in {
        assert(property !is null);
    }
    do {
        verifyAccess();

        auto metadata = metadataFor(property, this);

        if (auto readOnlyGet = metadata.onGetReadOnlyValue)
            return readOnlyGet(this);

        if (auto complete = metadata.onCompleteValue)
        {
            auto value = completeValue(property, complete, metadata.inherits);
            return value.empty ? Value(metadata.defaultValue) : value;
        }

        ValueOrigin origin;
        if (auto own = findOwnValue(property, origin))
            return Value(*own);

        if (metadata.inherits)
        {
            if (auto inherited = findInheritedValue(property))
                return Value(*inherited);
        }

        return Value(metadata.defaultValue);
    }

   /**
    * Where the value getValue returns comes from.
    *
    * For a property that computes its value there is nothing to name, and the
    * answer is ValueOrigin.default_.
    */
    ValueOrigin valueOrigin(immutable(Property) property) const
    in {
        assert(property !is null);
    }
    do {
        verifyAccess();

        auto metadata = metadataFor(property, this);

        if (metadata.onGetReadOnlyValue !is null)
            return ValueOrigin.default_;

        ValueOrigin origin;
        if (findOwnValue(property, origin) !is null)
            return origin;

        return metadata.inherits && findInheritedValue(property) !is null
            ? ValueOrigin.inherited
            : ValueOrigin.default_;
    }

   /**
    * Assigns a new value to a property.  Throws if the property is read-only,
    * if the value is not assignable to the property's type, or if a validator
    * rejects it.  Fires the change handlers when the effective value changes.
    */
    void setValue(immutable(Property) property, Value value)
    in {
        assert(property !is null);
    }
    do {
        verifyOpen();

        if (property.isReadOnly)
            throw new Exception("Property '" ~ property.name
                ~ "' is read-only and cannot be set directly.");

        // A bound property answers an assignment differently, and which way
        // depends on the binding: a two-way one carries the value to its
        // source and then shows whatever the source made of it, while a
        // one-way one is simply replaced -- writing to it is how you say you
        // want the value and not the connection.  WPF draws the same line.
        //
        // Only a binding of the program's own is replaced.  A one-way binding
        // that came with a style or a template stays where it is, covered by
        // the value for as long as there is one.  An animation is above all of
        // this: what is assigned while it runs shows once it is over.
        auto binding = bindingInEffect(property, ValueOrigin.local);

        if (binding !is null && binding.twoWay)
        {
            binding.writeBack(value);
            updateBound(property, binding);
            return;
        }

        releaseBinding(property);
        store(property, ValueOrigin.local, value);
    }

   /**
    * Gives the property a value on behalf of the user: what a control does with
    * a click, a key or a drag that changes something about it.
    *
    * It is an assignment that never breaks a connection.  A property that
    * follows nothing takes the value, and a two-way binding carries it to its
    * source.  One that follows its source one way stays as it is.  The program
    * has said where the value comes from, so it is for the program to decide
    * what the user gets, in the event the control raises.  Assigned instead, the
    * value would be shown once, and the control would not hear of the source
    * ever again.
    *
    * So whoever wants to know what has become of the value reads the property.
    * ---
    * protected override void click()
    * {
    *     offerValue(checkedProperty, Value(!checked));
    *     super.click();
    * }
    * ---
    *
    * An expression in a style or a template counts as a one-way binding, for as
    * long as it is what gives the property its value.  A plain value there is
    * covered, as by an assignment.
    */
    void offerValue(immutable(Property) property, Value value)
    in {
        assert(property !is null);
    }
    do {
        verifyOpen();

        // What an animation shows meanwhile does not matter, as in setValue.
        auto binding = bindingInEffect(property, ValueOrigin.local);

        if (binding !is null ? binding.twoWay : !isFollowing(property))
            setValue(property, value);
    }

   /**
    * Gives the property a value on behalf of a style, a template or an
    * animation.
    *
    * The value goes through the same checks as an assignment.  It is seen, and
    * reported as a change, only while nothing stronger covers it.
    *
    * Params:
    *     property = the property
    *     origin = on whose behalf
    *     value = its value
    *     follows = whether the value was worked out from something and will be
    *               given anew when that changes; see offerValue
    */
    package(cherry) void setValue(immutable(Property) property, ValueOrigin origin, Value value,
                                  bool follows = false)
    in {
        assert(property !is null);
        assert(origin > ValueOrigin.inherited, "nothing can be put there");
    }
    do {
        if (origin == ValueOrigin.local)
        {
            setValue(property, value);
            return;
        }

        verifyOpen();

        if (property.isReadOnly)
            throw new Exception("Property '" ~ property.name
                ~ "' is read-only and cannot be set directly.");

        releaseBinding(property, origin);
        store(property, origin, value, follows);
    }

   /**
    * Assigns a new value to a read-only property.  Possession of the
    * registration key is the write permission: keys cannot be created
    * outside the property module, so only code the owner shared the key
    * with can take this path.
    */
    void setValue(immutable(ReadOnlyPropertyKey) key, Value value)
    in {
        assert(key !is null);
    }
    do {
        verifyOpen();

        store(key.property, ValueOrigin.local, value);
    }

   /**
    * Removes any locally set value, reverting the property to what it would
    * have been without it: the value of a template or a style, whatever the
    * chain supplies for a property that inherits, or the default.
    *
    * Reported like any other change, because it is one: the effective value is
    * read before and after, and the handlers run when the two differ.  Nothing
    * distinguishes "reverted to 100" from "assigned 100" to a handler, and
    * nothing should: what a handler acts on is the value, not the route it
    * arrived by.
    */
    void clearValue(immutable(Property) property)
    in {
        assert(property !is null);
    }
    do {
        clearValue(property, ValueOrigin.local);
    }

    /// Takes back what one origin gave, and leaves the others alone.
    package(cherry) void clearValue(immutable(Property) property, ValueOrigin origin)
    in {
        assert(property !is null);
        assert(origin > ValueOrigin.inherited, "nothing can be put there");
    }
    do {
        verifyOpen();

        // Taking a value away changes the property as surely as giving it one.
        if (property.isReadOnly)
            throw new Exception("Property '" ~ property.name
                ~ "' is read-only and cannot be cleared directly.");

        // The connection goes with the value: clearing a bound property is how
        // you take the binding off.
        releaseBinding(property, origin);
        dropValue(property, origin);
    }

    /// The same for the value alone, whoever keeps writing it.
    private void dropValue(immutable(Property) property, ValueOrigin origin)
    {
        size_t index;
        immutable isLocal = origin == ValueOrigin.local;

        if (isLocal ? (property.id in _values) is null
                    : !findLayer(property.id, origin, index))
        {
            return;
        }

        immutable reachesOthers = isInherited(property);
        Former former;
        if (reachesOthers)
            former = handedDown(property);

        // Read through getValue rather than the table, so an inherited value or
        // a computed read-only one is what gets compared -- the removal only
        // uncovers whatever was underneath.
        Value oldValue = getValue(property);

        if (isLocal)
            _values.remove(property.id);
        else
            _layers = _layers[0 .. index] ~ _layers[index + 1 .. $];

        if (_given.length)
            _given.remove(bindingKey(property, origin));

        Value newValue = getValue(property);

        if (oldValue != newValue)
            notifyChanged(property, *metadataFor(property, this), oldValue, newValue);

        if (reachesOthers && former.differs(handedDown(property)))
            tellBelow(property, former);
    }

   /**
    * Whether the program has given the property a value of its own.  What a
    * style or a template supplies does not count; valueOrigin tells them apart.
    */
    bool hasLocalValue(immutable(Property) property) const
    {
        return (property.id in _values) !is null;
    }

   /**
    * Raised after a property's effective value has changed -- the way anything
    * outside this object hears about it.
    *
    * The third of the three notifications, and the only one an outsider can
    * use.  propertyChangedInternal above is an override point, so only a
    * subclass reaches it; the metadata's handler list is shared by every object
    * of the type, so a subscriber there hears about every instance.  This is
    * per object, which is what a binding needs: one target watching one source.
    *
    * The property is handed over rather than its name, so a subscriber compares
    * identities instead of strings.
    *
    * A frozen object has no changes to tell of and takes no subscribers.  Taking
    * one off is always possible, so nobody has to ask first whether it has been
    * frozen in the meantime.
    */
    @event auto onPropertyChanged()
    {
        return hasThread
            ? eventAccessor(&_propertyChanged)
            : EventAccessor!PropertyChangedHandler(&refuseSubscriber, (PropertyChangedHandler) { });
    }

   /**
    * Puts a property under a binding, and reads the source once so the target
    * starts in step.
    *
    * Any binding of the same origin is released first: a property follows one
    * source at a time.  One that came with a style stays under a binding of the
    * program's own, the way a plain value would.  The value the binding brings
    * is stored the way an assignment would store it, so validation, coercion and
    * the change notifications all apply -- a bound value is an ordinary value
    * that something else keeps writing.
    *
    * While the binding has no value to bring, the property is what it would be
    * without the binding.
    */
    void setBinding(immutable(Property) property, PropertyBinding binding)
    in {
        assert(property !is null);
        assert(binding !is null);
    }
    do {
        verifyOpen();

        if (property.isReadOnly)
            throw new Exception("Property '" ~ property.name
                ~ "' is read-only and cannot be bound.");

        releaseBinding(property, binding.origin);

        _bindings[bindingKey(property, binding.origin)] = binding;
        updateBound(property, binding);
    }

   /**
    * Takes the program's binding off a property, leaving whatever value it last
    * wrote.
    *
    * Does nothing if the property was not bound.
    */
    void releaseBinding(immutable(Property) property)
    in {
        assert(property !is null);
    }
    do {
        releaseBinding(property, ValueOrigin.local);
    }

    /// ditto, for a binding that came with a style or a template.
    package(cherry) void releaseBinding(immutable(Property) property, ValueOrigin origin)
    {
        if (!_bindings.length)
            return;

        immutable key = bindingKey(property, origin);

        if (auto bound = key in _bindings)
        {
            auto binding = *bound;

            _bindings.remove(key);
            binding.release();
        }
    }

    /// Whether a binding is currently driving the property, whoever put it there.
    bool hasBinding(immutable(Property) property) const
    {
        return bindingInEffect(property) !is null;
    }

   /*
    * Takes over what a binding has to say now.
    *
    * Straight to the store, bypassing the redirection in setValue: this *is*
    * the binding writing, so sending it back round would be the loop the
    * binding guards against.
    *
    * One that was taken off while the news of a change went round may still hear
    * of it, and has nothing to say here any more.
    */
    package void updateBound(immutable(Property) property, PropertyBinding binding)
    {
        immutable origin = binding.origin;
        auto bound = bindingKey(property, origin) in _bindings;

        if (bound is null || *bound !is binding)
            return;

        Value value;

        if (binding.read(value))
            store(property, origin, value);
        else
            dropValue(property, origin);
    }

protected:
   /**
    * The object that supplies inherited property values, or null when this
    * object has no inheritance context.  A layer with a tree overrides this to
    * return the node above; plain property-bearing objects do not inherit.
    *
    * A layer that overrides it overrides eachInheritanceChild along with it,
    * and calls inheritanceParentChanged whenever the answer changes.
    *
    * `const` and not `inout`: whoever asks only reads through the result, so a
    * mutable answer would be a qualifier every override has to carry for
    * nobody's benefit.
    * Unattributed for the same reason -- a layer answering this from a lookup
    * rather than from a field cannot honour `pure nothrow @nogc`, and the
    * readers do not need it.
    */
    @property const(CherryObject) inheritanceParent() const
    {
        return null;
    }

   /**
    * The same link seen from above: visits the objects this one is the
    * inheritanceParent of.
    *
    * It is how a change reaches those who inherit the value.  Reading walks up
    * and needs nothing from here, so an object left out still gets the right
    * value when it asks -- it is only never told that the value has changed.
    *
    * What is visited may change the tree, so an override walks a snapshot.
    */
    void eachInheritanceChild(scope void delegate(CherryObject child) visit)
    {
    }

   /**
    * To be called when the object has got another inheritanceParent, once the
    * tree is whole again: what it and everyone below it inherit may be
    * something else now, and this tells those for whom it is.
    *
    * Params:
    *     former = the inheritanceParent before, or null if there was none
    */
    final void inheritanceParentChanged(const(CherryObject) former)
    {
        foreach (property; inheritedProperties())
        {
            auto before = former is null ? Former.init : former.handedDown(property);
            const parent = inheritanceParent;

            if (before.differs(parent is null ? Former.init : parent.handedDown(property)))
                inheritedValueChanged(property, before);
        }
    }

   /**
    * Called when a property's effective value has changed, before either the
    * metadata's own change handlers or the object's onPropertyChanged event.
    *
    * The `Internal` is not decoration: this is the framework's own seam, and
    * the name outside is onPropertyChanged, the event anybody may subscribe to.
    *
    * The seam a layer above hooks its bookkeeping onto without the property
    * system learning what that bookkeeping is: Element reads the layout flags
    * here, and cherry.core stays free of anything in cherry.ui.
    *
    * It runs first so the framework has settled its own invariants -- the
    * element marked dirty, the layout pass queued -- before any handler gets
    * to look at the object.  A handler that reads a size is then reading one
    * the framework already agrees with.
    *
    * The resolved metadata is handed over rather than looked up again: whoever
    * writes the property has it already.
    */
    void propertyChangedInternal(immutable(Property) property,
                                 ref immutable(PropertyMetadata) metadata,
                                 const(Value) oldValue,
                                 const(Value) newValue)
    {
    }

   /**
    * Coerces the value of a property anew, to be called when something the
    * callback goes by has changed: the maximum of a range, for the value in it.
    *
    * It starts from what was given and not from what became of it, so a value that
    * was cut down comes back when there is room for it.  That is what makes the
    * order in which the two are assigned of no importance.
    *
    * The default is coerced too, but not for a property that inherits: there it
    * would cover what comes from above.
    */
    final void coerceValue(immutable(Property) property)
    in {
        assert(property !is null);
    }
    do {
        verifyOpen();

        auto metadata = metadataFor(property, this);
        auto coerce = metadata.onCoerceValue;

        if (coerce is null)
            return;

        // The weakest first: only the last of them can be the one in effect, and so
        // there is one change to tell of at most.
        if (!metadata.inherits)
        {
            auto standard = Value(metadata.defaultValue);

            if (coerce(this, standard) == standard)
                dropValue(property, ValueOrigin.default_);
            else
                place(property, *metadata, ValueOrigin.default_, standard);
        }

        foreach (origin; ValueOrigin.theme .. ValueOrigin.max + 1)
        {
            immutable from = cast(ValueOrigin) origin;

            if (auto given = findGivenValue(property, from))
                place(property, *metadata, from, Value(*given), isFollowing(property, from));
        }
    }

private:
   /*
    * Core assignment path: type-check, convert, validate, coerce, store,
    * notify.  Bypasses the read-only guard; external code reaches it only
    * through the ReadOnlyPropertyKey overload of setValue.
    */
    void store(immutable(Property) property, ValueOrigin origin, Value value,
               bool follows = false)
    {
        auto metadata = metadataFor(property, this);

        // 1. The value must be assignable to the property's declared type, and
        //    from here on it is of that type: a number given as an int to a
        //    float property is a float to everybody below.
        if (!property.accepts(value))
            throw new Exception("A value of type " ~ value.typeinfo.toString()
                ~ " cannot be assigned to property '" ~ property.name
                ~ "' of type " ~ property.type.toString() ~ ".");

        value = value.convertedTo(property.type);

        // 2. Let a validator reject the incoming value.
        if (auto validate = property.onValidateValue)
            if (!validate(value))
                throw new Exception("The value assigned to property '"
                    ~ property.name ~ "' failed validation.");

        place(property, *metadata, origin, value, follows);
    }

    /// The rest of it, for a value that is known to be a proper one.
    void place(immutable(Property) property, ref immutable(PropertyMetadata) metadata,
               ValueOrigin origin, Value value, bool follows = false)
    {
        // 3. Coerce the value into its final form, and hold it to the same
        //    rule as the caller.  A coerce callback is ordinary code and can
        //    return the wrong type; stored unchecked, that surfaces as a
        //    failure at the next read of the property, by which point nothing
        //    connects it to the coercion that caused it.
        if (auto coerce = metadata.onCoerceValue)
        {
            auto given = value;
            value = coerce(this, value);

            if (!property.accepts(value))
                throw new Exception("The coerce callback for property '"
                    ~ property.name ~ "' returned a value of type "
                    ~ value.typeinfo.toString() ~ ", which cannot be assigned to "
                    ~ property.type.toString() ~ ".");

            value = value.convertedTo(property.type);

            // What was given is kept where it became something else; see
            // coerceValue.
            if (value != given)
                _given[bindingKey(property, origin)] = given;
            else if (_given.length)
                _given.remove(bindingKey(property, origin));
        }

        // 4. Store, and notify only when the effective value actually changed.
        immutable reachesOthers = isInherited(property);
        Former former;
        if (reachesOthers)
            former = handedDown(property);

        Value oldValue = getValue(property);

        if (origin == ValueOrigin.local)
        {
            _values[property.id] = value;
        }
        else
        {
            size_t index;

            if (findLayer(property.id, origin, index))
            {
                _layers[index].value = value;
                _layers[index].follows = follows;
            }
            else
                _layers = _layers[0 .. index] ~ Layer(property.id, origin, follows, value)
                        ~ _layers[index .. $];
        }

        // Nothing is stronger than an assigned value but what lies in the
        // layers, and few objects have any.
        Value newValue = origin == ValueOrigin.local && !_layers.length
                         && metadata.onCompleteValue is null
            ? value
            : getValue(property);

        if (oldValue != newValue)
            notifyChanged(property, metadata, oldValue, newValue);

        // 5. Tell those who inherit it, whether or not anything changed here:
        //    the value may be one that this object only hands down.
        if (reachesOthers && former.differs(handedDown(property)))
            tellBelow(property, former);
    }

   /*
    * Tells everyone below that a value they may be inheriting has changed.
    *
    * What it was before travels along, because it can no longer be read.  What
    * it is now is read by each of them in turn: a handler on the way may change
    * it again, and the last thing anybody hears has to be the truth.
    */
    void tellBelow(immutable(Property) property, ref const(Former) former)
    {
        eachInheritanceChild((CherryObject child) {
            // Unless somebody told before it has taken it out in the meantime.
            if (child.inheritanceParent is this)
                child.inheritedValueChanged(property, former);
        });
    }

    /// ditto
    void inheritedValueChanged(immutable(Property) property, ref const(Former) former)
    {
        auto metadata = metadataFor(property, this);

        if (metadata.onCompleteValue !is null && metadata.inherits)
        {
            completedValueChanged(property, *metadata, former);
            return;
        }

        // A value of its own covers the change, for it and for all below it.
        if (hasOwnValue(property))
            return;

        if (metadata.inherits && metadata.onGetReadOnlyValue is null)
        {
            Value oldValue = former.existed ? Value(former.value) : Value(metadata.defaultValue);
            Value newValue = getValue(property);

            if (oldValue != newValue)
                notifyChanged(property, *metadata, oldValue, newValue);

            // One that a handler has just given it has been told of already.
            if (hasOwnValue(property))
                return;
        }

        tellBelow(property, former);
    }

   /*
    * The same for a property whose values are completed by the ones under them.  A
    * value of its own covers no more than it says.
    */
    void completedValueChanged(immutable(Property) property,
                               ref immutable(PropertyMetadata) metadata,
                               ref const(Former) former)
    {
        auto own = Former(completeOver(property, metadata.onCompleteValue, Value(former.value)));

        if (!own.differs(handedDown(property)))
            return;

        notifyChanged(property, metadata,
                      own.existed ? own.value : Value(metadata.defaultValue), getValue(property));
        tellBelow(property, own);
    }

   /*
    * The one place a property change is announced, shared by assignment, by
    * clearValue and by inheritance so that they cannot drift apart.
    */
    void notifyChanged(immutable(Property) property,
                       ref immutable(PropertyMetadata) metadata,
                       Value oldValue,
                       Value newValue)
    {
        propertyChangedInternal(property, metadata, oldValue, newValue);
        metadata.raisePropertyChanged(this, oldValue, newValue);

        // Guarded, because this is the path of every property write and arrange
        // writes actualWidth and actualHeight on every pass.  An object nobody
        // watches pays one test.
        if (!_propertyChanged.empty)
            _propertyChanged(this, property, oldValue, newValue);
    }

private:
   /*
    * The value in effect among those the object was given itself, and where it
    * comes from.  Null when nobody gave it one.  Whatever is stronger than the
    * limit is passed over; the limit is never below an assigned value.
    */
    const(Value)* findOwnValue(immutable(Property) property, out ValueOrigin origin,
                               ValueOrigin limit = ValueOrigin.max) const
    {
        auto assigned = property.id in _values;

        if (_layers.length)
        {
            // Strongest first, so where the property's layers begin is the one.
            immutable first = layersFrom(property.id, limit);

            if (first < _layers.length && _layers[first].property == property.id
                && (assigned is null || _layers[first].origin > ValueOrigin.local))
            {
                origin = _layers[first].origin;
                return &_layers[first].value;
            }
        }

        if (assigned !is null)
            origin = ValueOrigin.local;

        return assigned;
    }

   /*
    * Whether the value in effect, an animation aside, is one that a style or a
    * template works out and keeps up to date.
    */
    bool isFollowing(immutable(Property) property) const
    {
        ValueOrigin origin;
        return findOwnValue(property, origin, ValueOrigin.local) !is null
            && isFollowing(property, origin);
    }

    /// The same of the value from one origin.
    bool isFollowing(immutable(Property) property, ValueOrigin origin) const
    {
        size_t index;
        return findLayer(property.id, origin, index) && _layers[index].follows;
    }

    /// What one origin gave, before it was coerced, or null when it gave nothing.
    const(Value)* findGivenValue(immutable(Property) property, ValueOrigin origin) const
    {
        if (_given.length)
            if (auto given = bindingKey(property, origin) in _given)
                return given;

        if (origin == ValueOrigin.local)
            return property.id in _values;

        size_t index;
        return findLayer(property.id, origin, index) ? &_layers[index].value : null;
    }

    /// Whether the object was given a value itself, by whichever origin.
    bool hasOwnValue(immutable(Property) property) const
    {
        ValueOrigin origin;
        return findOwnValue(property, origin) !is null;
    }

   /*
    * The value of the nearest ancestor that was given one, by whichever origin:
    * a colour a style puts on a window reaches the text in it the same way an
    * assigned one does.
    */
    const(Value)* findInheritedValue(immutable(Property) property) const
    {
        auto ancestor = inheritanceParent;
        return ancestor is null ? null : ancestor.findValueBelow(property);
    }

   /*
    * What an object right below this one inherits, or null when nobody from
    * here up was given a value.  Recursive because a const class reference
    * cannot be rebound in a loop.
    */
    const(Value)* findValueBelow(immutable(Property) property) const
    {
        ValueOrigin origin;
        auto own = findOwnValue(property, origin);

        return own !is null ? own : findInheritedValue(property);
    }

   /*
    * What an object right below this one inherits, whichever way the property
    * works.
    */
    Former handedDown(immutable(Property) property) const
    {
        if (auto complete = metadataFor(property, this).onCompleteValue)
            return Former(completeValue(property, complete));

        return Former(findValueBelow(property));
    }

   /*
    * The value of a property that completes them, made of all there are from here
    * up; empty when there are none.
    */
    Value completeValue(immutable(Property) property, CompleteValueCallback complete,
                        bool inherits = true) const
    {
        const parent = inherits ? inheritanceParent : null;
        auto under = parent is null ? Value.init : parent.completeValue(property, complete);

        return completeOver(property, complete, under);
    }

    /// ditto, of the ones this object was given and one that lies under them.
    Value completeOver(immutable(Property) property, CompleteValueCallback complete,
                       Value under) const
    {
        void put(ref const Value own)
        {
            under = complete(own, under);
        }

        auto assigned = property.id in _values;

        if (_layers.length)
        {
            // Strongest first in there, and here the weakest has to come first.
            immutable first = layersFrom(property.id, ValueOrigin.max);
            size_t end = first;

            while (end < _layers.length && _layers[end].property == property.id)
                ++end;

            foreach_reverse (ref layer; _layers[first .. end])
            {
                if (assigned !is null && layer.origin > ValueOrigin.local)
                {
                    put(*assigned);
                    assigned = null;
                }

                put(layer.value);
            }
        }

        if (assigned !is null)
            put(*assigned);

        return under;
    }

   /*
    * An inherited value as it was before a change, and whether there was one.
    */
    struct Former
    {
        this(const(Value)* found)
        {
            if (found !is null)
            {
                existed = true;
                value = Value(*found);
            }
        }

        this(Value value)
        {
            existed = !value.empty;
            this.value = value;
        }

        bool differs(const Former now) const
        {
            return existed ? !now.existed || value != now.value : now.existed;
        }

        bool  existed;
        Value value;
    }

   /*
    * What a style, a template or an animation gave one property.
    */
    struct Layer
    {
        uint        property;
        ValueOrigin origin;
        bool        follows;
        Value       value;
    }

   /*
    * The place in _layers where a property's values from an origin and the
    * weaker ones begin -- which is also where a missing one belongs.
    */
    size_t layersFrom(uint property, ValueOrigin origin) const pure nothrow @nogc
    {
        size_t low = 0, high = _layers.length;

        while (low < high)
        {
            immutable middle = (low + high) / 2;
            const layer = &_layers[middle];

            immutable before = layer.property != property
                ? layer.property < property
                : layer.origin > origin;

            if (before)
                low = middle + 1;
            else
                high = middle;
        }

        return low;
    }

    /// Whether there is one from exactly this origin; index is its place either way.
    bool findLayer(uint property, ValueOrigin origin, out size_t index) const pure nothrow @nogc
    {
        index = layersFrom(property, origin);

        return index < _layers.length
            && _layers[index].property == property
            && _layers[index].origin == origin;
    }

   /*
    * The binding that wrote the value in effect, or null when nothing did or the
    * value is a plain one.  A binding that has no value at the moment counts as
    * if it had, for it keeps the place.
    *
    * Guarded on the table being non-empty, so an object with no bindings pays
    * one length read on the way past.
    */
    inout(PropertyBinding) bindingInEffect(immutable(Property) property,
                                           ValueOrigin limit = ValueOrigin.max) inout
    {
        if (!_bindings.length)
            return null;

        ValueOrigin origin;
        findOwnValue(property, origin, limit);

        // Without a value the origin is default_, and everything is looked at.
        for (int place = limit; place >= origin; --place)
            if (auto bound = bindingKey(property, cast(ValueOrigin) place) in _bindings)
                return *bound;

        return null;
    }

    static uint bindingKey(immutable(Property) property, ValueOrigin origin) pure nothrow
    {
        static assert(ValueOrigin.max < 8);
        return property.id << 3 | origin;
    }

    /// ditto, the other way round
    static immutable(Property) propertyOfKey(uint key)
    {
        return PropertyRegistry.get().find(key >> 3);
    }

    /// Whether the calling thread may change the object, and whether anybody may.
    void verifyOpen() const
    {
        verifyAccess();

        if (!hasThread)
            throw new Exception(typeid(this).name ~ " is frozen and cannot be changed.");
    }

    void refuseSubscriber(PropertyChangedHandler) const
    {
        throw new Exception(typeid(this).name ~ " is frozen and has no changes to tell of.");
    }

    // What the program assigned, by property id.
    Value[uint] _values;

    // What came from anywhere else, by property and then strongest first.  An
    // array and not a table: only an object with a style or a template has any,
    // it has about a dozen, and it reads them far more often than it writes.
    Layer[] _layers;

    // What was given, for the values that were coerced into something else.  Few
    // are, and getValue has nothing to do with them.  See bindingKey.
    Value[uint] _given;

    Multicast!PropertyChangedHandler _propertyChanged;

    // Beside the values rather than inside them: a bound property still stores
    // an ordinary value, and this only records who keeps writing it.  That is
    // what leaves getValue -- the hottest path in the framework -- untouched.
    // Keyed by property and origin together; see bindingKey.
    PropertyBinding[uint] _bindings;
}

/**
 * An object that can be frozen: from then on it stays as it is, and every thread may
 * read it.
 *
 * It is for what is made once and used in many places at a time, the way a brush is.
 * Until it is frozen it is an object like any other, belongs to the thread that has
 * made it and can be filled in, changed and bound there.  There is no way back.
 *
 * **Freezing goes all the way down.**  What the object is made of is frozen with it, a
 * pen with its brush.  If that is not possible for a part of it, nothing is frozen at
 * all.
 *
 * **What follows something else cannot be frozen.**  A brush whose colour is bound
 * would stop following without a word, so whoever asks for that gets an exception.
 *
 * **Nobody is told of anything any more**, so those who listened are let go, and a
 * binding that comes past a frozen object reads it and does not subscribe.  That is
 * what lets one brush serve any number of elements without keeping them in memory.
 *
 * To give one to another thread, freeze it first and hand it over by something that
 * keeps the order of the two, as Dispatcher.invokeAsync does.  A class with fields of
 * its own has to leave them alone once it is frozen: only what is in properties is
 * looked after here.
 */
abstract class Freezable : CherryObject
{
    /// Whether it stays as it is from now on.
    final @property bool isFrozen() const pure nothrow @nogc
    {
        // One and the same thing, so there is no moment at which other threads may
        // read it and this one may still change it.
        return !hasThread;
    }

   /**
    * Freezes the object with everything it is made of.  Does nothing if it is frozen
    * already.
    *
    * Throws if a property of it is bound, or if a part of it cannot be frozen.
    * Everything is as it was before then.
    */
    final void freeze()
    {
        if (isFrozen)
            return;

        Freezable[] all;
        gather(all);

        // Nobody goes through its parts any more to find that out.
        foreach (part; all)
            part._changedAt = part.lastChange;

        foreach (part; all)
        {
            part._propertyChanged = typeof(_propertyChanged).init;
            part.leaveThread();
        }
    }

protected:
   /**
    * Visits the objects that this one is made of, which are frozen along with it.
    *
    * Those in its properties are found here.  A class that keeps others somewhere else
    * adds them.
    */
    void eachPart(scope void delegate(DispatcherObject part) visit)
    {
        void look(ref Value value)
        {
            if (auto part = objectIn!DispatcherObject(value))
                visit(part);
        }

        foreach (ref value; _values)
            look(value);

        foreach (ref layer; _layers)
            look(layer.value);
    }

    override void propertyChangedInternal(immutable(Property) property,
                                          ref immutable(PropertyMetadata) metadata,
                                          const(Value) oldValue,
                                          const(Value) newValue)
    {
        super.propertyChangedInternal(property, metadata, oldValue, newValue);

        _changedAt = atomicOp!"+="(s_now, 1);

        if (!_isWatched)
            return;

        if (auto part = liveIn(newValue))
            part.watch();
        if (s_tell !is null)
            s_tell();
    }

package(cherry):
   /*
    * Has the thread told of every change from now on, of this object and of what it is
    * made of.
    *
    * For whoever shows something that is not frozen.  The object does not learn who that
    * is: it may serve any number of them, and would keep all of them in memory.  So they
    * hear that something has changed, and find out by lastChange whether it was theirs.
    */
    final void watch()
    {
        if (isFrozen || _isWatched)
            return;

        _isWatched = true;
        eachPart((DispatcherObject part) {
            if (auto freezable = cast(Freezable) part)
                freezable.watch();
        });
    }

    /// When it has changed last, or something it is made of: a moment to compare with
    /// `now`.
    final @property ulong lastChange()
    {
        // Two of them may be made of each other.
        if (isFrozen || _isAsked)
            return _changedAt;

        _isAsked = true;
        scope (exit) _isAsked = false;

        ulong latest = _changedAt;
        eachPart((DispatcherObject part) {
            if (auto freezable = cast(Freezable) part)
            {
                immutable changed = freezable.lastChange;
                if (changed > latest)
                    latest = changed;
            }
        });

        return latest;
    }

    /// The moment of the last change that any of these objects has seen.
    static @property ulong now() nothrow @nogc
    {
        return atomicLoad(s_now);
    }

    /// Whom to tell on this thread when something that is watched has changed.  There is
    /// one of them at a time.
    static void onWatchedChange(void delegate() tell) nothrow @nogc
    {
        s_tell = tell;
    }

private:
    // Counts the changes.  One clock for all threads, because something frozen may come
    // from another one.
    shared static ulong    s_now;
    static void delegate() s_tell;

    ulong _changedAt;
    bool  _isWatched;
    bool  _isAsked;

    /// Adds itself and its parts to the list, unless one of them cannot be frozen.
    void gather(ref Freezable[] all)
    {
        if (isFrozen)
            return;

        // Two of them may be made of each other.
        foreach (known; all)
            if (known is this)
                return;

        verifyAccess();

        foreach (key, binding; _bindings)
            throw new Exception(typeid(this).name ~ " cannot be frozen: its property '"
                ~ propertyOfKey(key).name ~ "' is bound.");

        all ~= this;

        eachPart((DispatcherObject part) {
            auto freezable = cast(Freezable) part;

            if (freezable is null)
                throw new Exception(typeid(this).name ~ " cannot be frozen: it is made of a "
                    ~ typeid(part).name ~ ", which cannot be frozen.");

            freezable.gather(all);
        });
    }
}

/**
 * Freezes the object that a value holds, if it holds one that can be frozen.
 *
 * For whoever keeps the value for others, any number of them and at any time.
 */
package(cherry) void freezeIn(ref Value value)
{
    if (auto freezable = objectIn!Freezable(value))
        freezable.freeze();
}

/// The object in a value that may still change, or null if there is none.
package(cherry) Freezable liveIn(const(Value) value)
{
    auto held = Value(value);
    auto freezable = objectIn!Freezable(held);

    return freezable is null || freezable.isFrozen ? null : freezable;
}

/// The object that a value holds, or null if it is not of this class or no object.
private T objectIn(T)(ref Value value)
{
    // Not by way of get, which would have the types compared first, a class at a time.
    return value.typeinfo.type == Rtti.Type.Class ? cast(T) *cast(Object*) value.ptr : null;
}

/// What onPropertyChanged hands a subscriber.
alias PropertyChangedHandler = void delegate(CherryObject sender,
                                             immutable(Property) property,
                                             const(Value) oldValue,
                                             const(Value) newValue);

unittest
{
    // A property whose values are completed by the ones under them: here a text of
    // three letters, with a dot for each that is left open.
    static Value fill(const(Value) value, const(Value) under)
    {
        if (under.empty)
            return Value(value);

        auto letters = value.get!string.dup;
        foreach (i, ref letter; letters)
            if (letter == '.')
                letter = under.get!string[i];

        return Value(letters.idup);
    }

    static class Node : CherryObject
    {
        Node   parent;
        Node[] children;

        Node add()
        {
            auto child = new Node;
            children ~= child;
            child.parent = this;
            child.listen();
            child.inheritanceParentChanged(null);
            return child;
        }

        void listen()
        {
            onPropertyChanged ~= (CherryObject, immutable(Property), const(Value) was, const(Value) now) {
                heard ~= was.get!string ~ ">" ~ now.get!string;
            };
        }

        string[] take() { auto all = heard; heard = null; return all; }
        string[] heard;

    protected:
        override @property const(CherryObject) inheritanceParent() const { return parent; }

        override void eachInheritanceChild(scope void delegate(CherryObject) visit)
        {
            foreach (child; children)
                visit(child);
        }
    }

    PropertyMetadata meta;
    meta.defaultValue = Value("...");
    meta.inherits = true;
    meta.onCompleteValue = &fill;
    auto letters = Property.register("letters", getRtti!string(), getRtti!Node(), meta);

    string of(Node node)
    {
        return node.getValue(letters).get!string;
    }

    auto top = new Node;
    top.listen();
    auto middle = top.add();
    auto low = middle.add();

    assert(of(low) == "...", "the default, as nobody has said anything");
    assert(low.take is null);

    // One value covers another only where it says something.
    top.setValue(letters, Value("abc"));
    middle.setValue(letters, Value(".X."));
    assert(of(top) == "abc" && of(middle) == "aXc" && of(low) == "aXc");
    assert(top.take == ["...>abc"]);
    assert(middle.take == ["...>abc", "abc>aXc"] && low.take == ["...>abc", "abc>aXc"]);

    // So a change above comes through, for the one with a value and for those below.
    top.setValue(letters, Value("def"));
    assert(of(middle) == "dXf" && of(low) == "dXf");
    assert(middle.take == ["aXc>dXf"] && low.take == ["aXc>dXf"]);

    // And one that is covered is none for them.
    top.setValue(letters, Value("dzf"));
    assert(top.take == ["abc>def", "def>dzf"] && middle.take is null && low.take is null);

    // The same between the values that one object has from several sides, in the order
    // of their strength and not of their coming.
    middle.setValue(letters, ValueOrigin.animation, Value("..Z"));
    middle.setValue(letters, ValueOrigin.theme, Value("tt."));
    middle.setValue(letters, ValueOrigin.style, Value("s.."));
    assert(of(middle) == "sXZ" && of(low) == "sXZ");
    middle.clearValue(letters);
    assert(of(middle) == "stZ");
    assert(middle.valueOrigin(letters) == ValueOrigin.animation, "the strongest one there is");
    middle.clearValue(letters, ValueOrigin.animation);
    middle.clearValue(letters, ValueOrigin.style);
    assert(of(middle) == "ttf");
    middle.clearValue(letters, ValueOrigin.theme);
    assert(of(middle) == "dzf" && of(low) == "dzf");

    // Another place in the tree brings other values to complete them with.
    low.setValue(letters, Value("..L"));
    low.take();
    low.parent = null;
    low.inheritanceParentChanged(middle);
    assert(of(low) == "..L" && low.take == ["dzL>..L"]);

    low.clearValue(letters);
    assert(of(low) == "...", "and the default is back when nothing is left");
}
