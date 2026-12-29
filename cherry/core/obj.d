module cherry.core.obj;

import cherry.core.rtti;
import cherry.core.value;
import cherry.core.property;
import cherry.core.threading;
import cherry.core.multicast;

/**
 * Base class for every object that participates in the Cherry property system.
 *
 * Property values live in a sparse per-instance store keyed by property id, so
 * an object only pays for the properties it actually sets; everything else
 * resolves to the (optionally per-type overridden) default carried by the
 * property's metadata.
 *
 * Deriving from DispatcherObject binds every instance to the dispatcher of
 * the thread that created it, which is what makes the affinity checks below
 * meaningful.
 */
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
    /// The source's value right now.
    Value read();

    /// Whether writes to the target travel back to the source.
    @property bool twoWay();

    /// Sends a value to the source.  Only ever called on a two-way binding.
    void writeBack(Value value);

    /// Unsubscribes from the source; the target is letting go.
    void release();
}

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
    * Returns the effective value of a property: the locally set value if one
    * exists; otherwise, for properties whose metadata sets `inherits`, the
    * nearest inherited value down the inheritance chain; otherwise the
    * metadata default.  Read-only properties compute their value through
    * the metadata callback.
    */
    Value getValue(immutable(Property) property) const
    in {
        assert(property !is null);
    }
    do {
        verifyAccess();

        immutable metadata = resolveMetadata(property);

        if (auto readOnlyGet = metadata.onGetReadOnlyValue)
            return readOnlyGet(this);

        if (auto stored = property.id in _values)
            return Value(*stored);

        if (metadata.inherits)
        {
            Value inherited;
            auto ancestor = inheritanceParent;
            if (ancestor !is null && ancestor.findInheritedValue(property, inherited))
                return inherited;
        }

        return Value(metadata.defaultValue);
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
        verifyAccess();

        if (property.isReadOnly)
            throw new Exception("Property '" ~ property.name
                ~ "' is read-only and cannot be set directly.");

        // A bound property answers an assignment differently, and which way
        // depends on the binding: a two-way one carries the value to its
        // source and then shows whatever the source made of it, while a
        // one-way one is simply replaced -- writing to it is how you say you
        // want the value and not the connection.  WPF draws the same line.
        //
        // Guarded on the table being non-empty, so an object with no bindings
        // pays one length read on the way past.
        if (_bindings.length)
        {
            if (auto bound = property.id in _bindings)
            {
                auto binding = *bound;

                if (binding.twoWay)
                {
                    binding.writeBack(value);
                    setValueCore(property, binding.read());
                    return;
                }

                releaseBinding(property);
            }
        }

        setValueCore(property, value);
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
        verifyAccess();

        setValueCore(key.property, value);
    }

   /**
    * Removes any locally set value, reverting the property to its default --
    * or, for a property that inherits, to whatever the chain supplies.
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
        verifyAccess();

        // The connection goes with the value: clearing a bound property is how
        // you take the binding off.
        releaseBinding(property);

        if ((property.id in _values) is null)
            return;

        immutable metadata = resolveMetadata(property);

        // Read through getValue rather than the table, so an inherited value or
        // a computed read-only one is what gets compared -- the removal only
        // uncovers whatever was underneath.
        Value oldValue = getValue(property);
        _values.remove(property.id);
        Value newValue = getValue(property);

        if (oldValue != newValue)
            notifyChanged(property, metadata, oldValue, newValue);
    }

   /**
    * Whether a local (non-default) value is currently set for the property.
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
    */
    @event auto onPropertyChanged()
    {
        return eventAccessor(&_propertyChanged);
    }

   /**
    * Puts a property under a binding, and reads the source once so the target
    * starts in step.
    *
    * Any binding already on the property is released first: a property follows
    * one source at a time.  The value the binding brings is stored the way an
    * assignment would store it, so validation, coercion and the change
    * notifications all apply -- a bound value is an ordinary value that
    * something else keeps writing.
    */
    void setBinding(immutable(Property) property, PropertyBinding binding)
    in {
        assert(property !is null);
        assert(binding !is null);
    }
    do {
        verifyAccess();

        if (property.isReadOnly)
            throw new Exception("Property '" ~ property.name
                ~ "' is read-only and cannot be bound.");

        releaseBinding(property);

        _bindings[property.id] = binding;
        setValueCore(property, binding.read());
    }

   /**
    * Takes the binding off a property, leaving whatever value it last wrote.
    *
    * Does nothing if the property was not bound.
    */
    void releaseBinding(immutable(Property) property)
    in {
        assert(property !is null);
    }
    do {
        if (!_bindings.length)
            return;

        if (auto bound = property.id in _bindings)
        {
            bound.release();
            _bindings.remove(property.id);
        }
    }

    /// Whether a binding is currently driving the property.
    bool hasBinding(immutable(Property) property) const
    {
        return _bindings.length != 0 && (property.id in _bindings) !is null;
    }

   /*
    * The way a binding writes the value it just pulled from its source.
    *
    * Straight to setValueCore, bypassing the redirection in setValue: this
    * *is* the binding writing, so sending it back round would be the loop the
    * binding guards against.
    */
    package void applyBoundValue(immutable(Property) property, Value value)
    {
        setValueCore(property, value);
    }

protected:
   /**
    * The object that supplies inherited property values, or null when this
    * object has no inheritance context.  A layer with a tree overrides this to
    * return the node above; plain property-bearing objects do not inherit.
    *
    * `const` and not `inout`: the only two readers are getValue and
    * findInheritedValue, both `const` and neither writing through the result,
    * so a mutable answer would be a qualifier every override has to carry for
    * nobody's benefit.  Unattributed for the same reason -- a layer answering
    * this from a lookup rather than from a field cannot honour `pure nothrow
    * @nogc`, and neither reader needs it.
    */
    @property const(CherryObject) inheritanceParent() const
    {
        return null;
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
    * The resolved metadata is handed over rather than looked up again:
    * resolving walks the class hierarchy under the registry lock, and this is
    * on the path of every property write.
    */
    void propertyChangedInternal(immutable(Property) property,
                                 ref immutable(PropertyMetadata) metadata,
                                 const(Value) oldValue,
                                 const(Value) newValue)
    {
    }

private:
   /*
    * The type rule in one place.  An empty Value fits any property: it is not
    * a value of the wrong type but the absence of one, and a property may be
    * left without a value whatever its type.
    *
    * A property *declared* as Value takes anything, and that is not a hole in
    * the check but the point of the type: Value is what this framework has
    * instead of `object`, so naming it as a property's type is how a property
    * says it holds whatever it is given -- WPF spells the same thing
    * `typeof(object)`, and ContentControl.Content is the reason either exists.
    * Every other declared type is checked exactly as before.
    *
    * The clause comes last so it costs nothing: a property that does fit its
    * value has already returned by then, and what reaches here would otherwise
    * be on its way to an exception.
    */
    static bool fits(immutable(Property) property, ref const Value value)
    {
        return value.empty
            || property.type.isAssignableFrom(value.typeinfo)
            || property.type.isSameUnqualifiedType(getRtti!Value());
    }

   /*
    * Core assignment path: type-check, validate, coerce, store, notify.
    * Bypasses the read-only guard; external code reaches it only through
    * the ReadOnlyPropertyKey overload of setValue.
    */
    void setValueCore(immutable(Property) property, Value value)
    {
        immutable metadata = resolveMetadata(property);

        // 1. The value must be assignable to the property's declared type.
        if (!fits(property, value))
            throw new Exception("A value of type " ~ value.typeinfo.toString()
                ~ " cannot be assigned to property '" ~ property.name
                ~ "' of type " ~ property.type.toString() ~ ".");

        // 2. Let a validator reject the incoming value.
        if (auto validate = property.onValidateValue)
            if (!validate(value))
                throw new Exception("The value assigned to property '"
                    ~ property.name ~ "' failed validation.");

        // 3. Coerce the value into its final form, and hold it to the same
        //    rule as the caller.  A coerce callback is ordinary code and can
        //    return the wrong type; stored unchecked, that surfaces as a
        //    failure at the next read of the property, by which point nothing
        //    connects it to the coercion that caused it.
        if (auto coerce = metadata.onCoerceValue)
        {
            value = coerce(this, value);

            if (!fits(property, value))
                throw new Exception("The coerce callback for property '"
                    ~ property.name ~ "' returned a value of type "
                    ~ value.typeinfo.toString() ~ ", which cannot be assigned to "
                    ~ property.type.toString() ~ ".");
        }

        // 4. Store, and notify only when the effective value actually changed.
        Value oldValue = getValue(property);
        _values[property.id] = value;

        if (oldValue != value)
            notifyChanged(property, metadata, oldValue, value);
    }

   /*
    * The one place a property change is announced, shared by assignment and by
    * clearValue so the two cannot drift apart.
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
    * Walks the inheritance chain starting at this object, looking for the
    * nearest locally set value of the property.  The caller has already
    * checked its own local store, so this is invoked on the parent.
    * Recursive because a const class reference cannot be rebound in a loop.
    */
    bool findInheritedValue(immutable(Property) property, out Value result) const
    {
        if (auto stored = property.id in _values)
        {
            result = Value(*stored);
            return true;
        }

        auto ancestor = inheritanceParent;
        return ancestor !is null && ancestor.findInheritedValue(property, result);
    }

    immutable(PropertyMetadata) resolveMetadata(immutable(Property) property) const
    {
        auto dynamicType = rtti;
        if (dynamicType !is null)
            return property.getMetadata(dynamicType);

        return property.defaultMetadata;
    }

    Value[uint] _values;

    Multicast!PropertyChangedHandler _propertyChanged;

    // Beside the values rather than inside them: a bound property still stores
    // an ordinary value, and this only records who keeps writing it.  That is
    // what leaves getValue -- the hottest path in the framework -- untouched.
    PropertyBinding[uint] _bindings;
}

/// What onPropertyChanged hands a subscriber.
alias PropertyChangedHandler = void delegate(CherryObject sender,
                                             immutable(Property) property,
                                             const(Value) oldValue,
                                             const(Value) newValue);


