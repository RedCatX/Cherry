module cherry.core.property;

import cherry.core.rtti;
import cherry.core.value;
import cherry.core.multicast;
import cherry.core.obj;

import core.atomic : atomicLoad, atomicOp;

alias PropertyChangedCallback = void function(const(Object), const(Value), const(Value));
alias PropertyChangedCallbackList = Multicast!PropertyChangedCallback;
alias CoerceValueCallback = Value function(Object, Value);
alias CompleteValueCallback = Value function(const(Value) value, const(Value) under);
alias ValidateValueCallback = bool function(const(Value));
alias GetReadOnlyValueCallback = Value function(const(Object));

struct PropertyMetadata
{
    @property bool affectsMeasure() pure const nothrow
    {
        return getFlag(Flags.affectsMeasure);
    }

    @property void affectsMeasure(bool value) pure nothrow
    {
        setFlag(Flags.affectsMeasure, value);
    }

    @property bool affectsArrange() pure const nothrow
    {
        return getFlag(Flags.affectsArrange);
    }

    @property void affectsArrange(bool value) pure nothrow
    {
        setFlag(Flags.affectsArrange, value);
    }

    @property bool affectsParentMeasure() pure const nothrow
    {
        return getFlag(Flags.affectsParentMeasure);
    }

    @property void affectsParentMeasure(bool value) pure nothrow
    {
        setFlag(Flags.affectsParentMeasure, value);
    }

    @property bool affectsParentArrange() pure const nothrow
    {
        return getFlag(Flags.affectsParentArrange);
    }

    @property void affectsParentArrange(bool value) pure nothrow
    {
        setFlag(Flags.affectsParentArrange, value);
    }

    @property bool affectsRender() pure const nothrow
    {
        return getFlag(Flags.affectsRender);
    }

    @property void affectsRender(bool value) pure nothrow
    {
        setFlag(Flags.affectsRender, value);
    }

    @property bool isAnimationProhibited() pure const nothrow
    {
        return getFlag(Flags.isAnimationProhibited);
    }

    @property void isAnimationProhibited(bool value) pure nothrow
    {
        setFlag(Flags.isAnimationProhibited, value);
    }

    @property bool inherits() pure const nothrow
    {
        return getFlag(Flags.inherits);
    }

    @property void inherits(bool value) pure nothrow
    {
        setFlag(Flags.inherits, value);
    }

    @property bool journaled() pure const nothrow
    {
        return getFlag(Flags.journaled);
    }

    @property void journaled(bool value) pure nothrow
    {
        setFlag(Flags.journaled, value);
    }

    @property bool notBindable() pure const nothrow
    {
        return getFlag(Flags.notBindable);
    }

    @property void notBindable(bool value) pure nothrow
    {
        setFlag(Flags.notBindable, value);
    }

   /**
    * Whether a binding written without a direction is two-way.
    *
    * The direction of a binding is usually not worth writing: a property people
    * type into wants their typing to reach the source, and one that only
    * displays does not.  So the target says which it is, and markup spells the
    * exception rather than the rule -- `@path` follows this flag, `@@path`
    * insists on two-way whatever it says.  WPF settles it the same way, with
    * BindsTwoWayByDefault on the metadata.
    *
    * Nothing sets it yet.  It belongs to editable controls, and the first will
    * be TextBox; the place is taken now so the question does not later ask to
    * be answered in the markup instead.
    */
    @property bool bindsTwoWayByDefault() pure const nothrow
    {
        return getFlag(Flags.bindsTwoWayByDefault);
    }

    /// ditto
    @property void bindsTwoWayByDefault(bool value) pure nothrow
    {
        setFlag(Flags.bindsTwoWayByDefault, value);
    }

    @property bool subPropertiesDoNotAffectRender() pure const nothrow
    {
        return getFlag(Flags.subPropertiesDoNotAffectRender);
    }

    @property void subPropertiesDoNotAffectRender(bool value) pure nothrow
    {
        setFlag(Flags.subPropertiesDoNotAffectRender, value);
    }

    @property const(Value) defaultValue() const
    {
        return _defaultValue;
    }

    @property void defaultValue(const(Value) v)
    {
        _defaultValue = v;
        setFlag(Flags.defaultValueModified, true);
    }

    @property GetReadOnlyValueCallback onGetReadOnlyValue() pure const nothrow
    {
        return _onGetReadOnlyValue;
    }

    @property void onGetReadOnlyValue(GetReadOnlyValueCallback callback) pure nothrow
    {
        _onGetReadOnlyValue = callback;
    }

    @property ref PropertyChangedCallbackList onPropertyChanged()
    {
        return _onPropertyChanged; 
    }

   /**
    * Invokes the registered property-changed handlers in order.  Callable on
    * an immutable metadata instance, as returned by Property.getMetadata.
    */
    void raisePropertyChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue) const
    {
        _onPropertyChanged(obj, oldValue, newValue);
    }

    @property CoerceValueCallback onCoerceValue() pure const nothrow
    {
        return _onCoerceValue;
    }

    @property void onCoerceValue(CoerceValueCallback callback) pure nothrow
    {
        _onCoerceValue = callback;
    }

   /**
    * For a property whose values may leave something open: makes one value of the
    * one an object was given and of what the property would be without it, which is
    * empty when nobody has said anything.
    *
    * What it returns is what getValue does, so a value covers what is under it only
    * where it has something to say.  A palette with one colour in it goes on having
    * all the others from the window.
    *
    * It is asked at every reading, and has to return the same for the same two: a
    * new object each time would pass for a change each time.
    */
    @property CompleteValueCallback onCompleteValue() pure const nothrow
    {
        return _onCompleteValue;
    }

    /// ditto
    @property void onCompleteValue(CompleteValueCallback callback) pure nothrow
    {
        _onCompleteValue = callback;
    }

protected:
    @property bool defaultValueWasSet() pure const nothrow
    {
        return getFlag(Flags.defaultValueModified);
    }

    @property bool changed() pure const nothrow
    {
        return _flags != 0 
			|| _onGetReadOnlyValue != null
			|| _onCoerceValue != null
			|| _onCompleteValue != null
			|| !_onPropertyChanged.empty;
    }

private:
    enum Flags : ushort
    {
        // Property affects measurement
        affectsMeasure                 = 0x001,
        // Property affects arragement
        affectsArrange                 = 0x002,
        // Property affects parent's measurement
        affectsParentMeasure           = 0x004,
        // Property affects parent's arrangement
        affectsParentArrange           = 0x008,
        // Property affects rendering
        affectsRender                  = 0x010,
        // Property inherits to children
        isAnimationProhibited          = 0x020,
        inherits                       = 0x040,
        journaled                      = 0x080,
        // Property does not support data binding
        notBindable                    = 0x100,
        // Property's subproperties do not affect rendering.
        // For instance, a property X may have a subproperty Y.
        // Changing X.Y does not require rendering to be updated.
        subPropertiesDoNotAffectRender = 0x200,
        // A binding on this property is two-way unless the markup says
        // otherwise -- what a property people type into declares.
        bindsTwoWayByDefault           = 0x400,
        // The two below are the framework's own and stay outside the mask: a
        // derived type must not inherit them from the metadata it overrides.
        isReadOnlyProperty             = 0x800,
        defaultValueModified           = 0x1000,
        userDefinedFlagsMask           = 0x7FF
    }

    bool getFlag(Flags flag) pure const nothrow
    {
        return (_flags & flag) != 0;
    }

    void setFlag(Flags flag, bool value) pure nothrow
    {
        if (value)
        {
            _flags |= flag;
        }
        else
        {
            _flags &= (~flag);
        }
    }

    void merge(immutable(PropertyMetadata) baseMetadata)
    {
        // Take source default if this default was never set
        if (!getFlag(Flags.defaultValueModified))
            _defaultValue = baseMetadata._defaultValue;
  
        if (!baseMetadata._onPropertyChanged.empty)
        {
            // Build the handler list such that handlers added
            // via OverrideMetadata are called last (base invocation first)
            PropertyChangedCallbackList handlers;
            handlers ~= baseMetadata._onPropertyChanged;
            handlers ~= _onPropertyChanged;
            _onPropertyChanged = handlers;
        }

        if (_onCoerceValue == null)
            _onCoerceValue = baseMetadata._onCoerceValue;

        if (_onCompleteValue == null)
            _onCompleteValue = baseMetadata._onCompleteValue;

        _flags |= (baseMetadata._flags & Flags.userDefinedFlagsMask);
    }

    Value                       _defaultValue;
    GetReadOnlyValueCallback    _onGetReadOnlyValue;
    PropertyChangedCallbackList _onPropertyChanged;
    CoerceValueCallback         _onCoerceValue;
    CompleteValueCallback       _onCompleteValue;
    ushort                      _flags;
}

unittest
{
    PropertyMetadata meta;
    // Flags test
    assert(!meta.affectsMeasure);
    meta.affectsMeasure = true;
    assert(meta.affectsMeasure);
    assert(!meta.affectsArrange);
    meta.affectsArrange = true;
    assert(meta.affectsArrange);
    assert(!meta.affectsParentMeasure);
    meta.affectsParentMeasure = true;
    assert(meta.affectsParentMeasure);
    assert(!meta.affectsParentArrange);
    meta.affectsParentArrange = true;
    assert(meta.affectsParentArrange);
    assert(!meta.affectsRender);
    meta.affectsRender = true;
    assert(meta.affectsRender);
    assert(!meta.isAnimationProhibited);
    meta.isAnimationProhibited = true;
    assert(meta.isAnimationProhibited);
    assert(!meta.inherits);
    meta.inherits = true;
    assert(meta.inherits);
    assert(!meta.journaled);
    meta.journaled = true;
    assert(meta.journaled);
    assert(!meta.notBindable);
    meta.notBindable = true;
    assert(meta.notBindable);
    assert(!meta.subPropertiesDoNotAffectRender);
    meta.subPropertiesDoNotAffectRender = true;
    assert(meta.subPropertiesDoNotAffectRender);
    // Callbacks test
    static void fun1(const(Object), const(Value), const(Value)) {}
    static void fun2(const(Object), const(Value), const(Value)) {}
    assert(meta.onPropertyChanged.empty);
    meta.onPropertyChanged ~= &fun1;
    meta.onPropertyChanged ~= &fun2;
    assert(!meta.onPropertyChanged.empty);
    assert(meta.onPropertyChanged.delegates.length == 2);
    assert(meta.onPropertyChanged.delegates[0] == &fun1);
    assert(meta.onPropertyChanged.delegates[1] == &fun2);
    
    // Merge test
    meta._flags = 0;
    assert(meta.defaultValue.empty);
    assert(!meta.defaultValueWasSet);
    meta.defaultValue = Value(10);
    assert(meta.defaultValueWasSet);
    assert(!meta.defaultValue.empty);
    assert(meta.defaultValue.get!int == 10);
    meta.affectsMeasure = true;
    meta.affectsParentMeasure = true;
    meta.isAnimationProhibited = true;
    meta.inherits = true;
    assert(meta.affectsMeasure);
    assert(meta.affectsParentMeasure);
    assert(meta.isAnimationProhibited);
    assert(meta.inherits);
    assert(!meta.affectsArrange);
    assert(!meta.affectsParentArrange);
    assert(!meta.affectsRender);

    PropertyMetadata baseMetadata;
    baseMetadata.affectsArrange = true;
    baseMetadata.affectsParentArrange = true;
    baseMetadata.affectsRender = true;
    static void fun3(const(Object), const(Value), const(Value)) {}
    static Value fun4(Object, Value v) { return v; }
    baseMetadata.onPropertyChanged = &fun3;
    assert(!baseMetadata.onPropertyChanged.empty);
    assert(baseMetadata.onPropertyChanged.delegates.length == 1);
    assert(baseMetadata.onPropertyChanged.delegates[0] == &fun3);
    assert(baseMetadata.onCoerceValue == null);
    baseMetadata.onCoerceValue = &fun4;
    assert(baseMetadata.onCoerceValue == &fun4);
    meta.merge(cast(immutable PropertyMetadata) baseMetadata);
    assert(!meta.defaultValue.empty);
    assert(meta.defaultValue.get!int == 10);
    assert(meta.affectsMeasure);
    assert(meta.affectsParentMeasure);
    assert(meta.isAnimationProhibited);
    assert(meta.inherits);
    assert(meta.affectsArrange);
    assert(meta.affectsParentArrange);
    assert(meta.affectsRender);
    assert(!meta.onPropertyChanged.empty);
    assert(meta.onPropertyChanged.delegates.length == 3);
    assert(meta.onPropertyChanged.delegates[0] == &fun3);
    assert(meta.onPropertyChanged.delegates[1] == &fun1);
    assert(meta.onPropertyChanged.delegates[2] == &fun2);
    assert(meta.onCoerceValue == &fun4);
}

/**
 * Grants the right to set a read-only property.
 *
 * A key is returned only by Property.registerReadOnly and
 * Property.registerAttachedReadOnly; the private constructor makes it
 * unforgeable outside this module.  The registering code keeps the key
 * private and publishes key.property for readers, so possession of the key
 * is the write permission (the analogue of WPF's DependencyPropertyKey).
 */
final immutable class ReadOnlyPropertyKey
{
   /**
    * The read-only property this key can write.
    */
    @property immutable(Property) property() pure const nothrow
    {
        return _property;
    }

private:
    this(immutable(Property) property)
    {
        _property = property;
    }

    Property _property;
}

final immutable class Property
{
   /**
    * Register a new Cherry Property
    *
    * Params:
    *     name = Name of property
    *     type = Type of the property
    *     ownerType = Type that is registering the property
    *     metadata = Metadata of the property
    *     validateValueCallback = Provides additional value validation outside automatic type validation
    *
    * Returns:
    *     A new registred immutable Property object
    */
    static immutable(Property) register(string name, 
                                        immutable(Rtti) type,
                                        immutable(RttiClassType) ownerType,
                                        PropertyMetadata metadata = PropertyMetadata.init,
                                        ValidateValueCallback validateValueCallback = null)
    in {
        assert(name != null && name != "");
        assert(type !is null);
        assert(ownerType !is null);
    }
    body {
        return registerCore(name, type, ownerType, metadata, validateValueCallback, cast(Flags) 0);
    }

   /*
    * The body of every registration.  Flags travel to the constructor rather
    * than being stamped on afterwards, so a property is never briefly visible
    * as something it is not -- and so the two that are read on the hot path
    * can live on the property itself instead of in shared mutable state.
    */
    private static immutable(Property) registerCore(string name,
                                                    immutable(Rtti) type,
                                                    immutable(RttiClassType) ownerType,
                                                    PropertyMetadata metadata,
                                                    ValidateValueCallback validateValueCallback,
                                                    Flags flags)
    {
        PropertyMetadata defaultMetadata;
        if (metadata.changed && metadata.defaultValueWasSet)
		{
            defaultMetadata.defaultValue = metadata.defaultValue;
		}
        else
		{
            defaultMetadata = makeDefaultMetadata(type, validateValueCallback, ownerType.name ~ '.' ~ name);
		}

        immutable(Property) property = new immutable(Property)(name, type, ownerType, defaultMetadata, validateValueCallback, flags);

        if (metadata.changed)
        {
            property.overrideMetadata(ownerType, metadata);
        }

        return property;
    }

    /**
    * Register a new read-only property.
    * Calling this version restricts the property such that it can only  
    * be set via the CherryObject.setValue overload taking the returned key.
    *
    * Params:
    *     name = Name of property
    *     type = Type of the property
    *     ownerType = Type that is registering the property
    *     metadata = Type metadata of the property
    *     validateValueCallback = Provides additional value validation outside automatic type validation
    *
    * Returns:
    *     A new registred immutable Property object
    */
    static immutable(ReadOnlyPropertyKey) registerReadOnly(string name, 
												immutable(Rtti) type,
												immutable(RttiClassType) ownerType,                                                      
                                                PropertyMetadata metadata = PropertyMetadata.init,
                                                ValidateValueCallback validateValueCallback = null)
    {
        auto property = registerCore(name, type, ownerType, metadata, validateValueCallback,
                                     Flags.isReadOnlyProperty);
        return new immutable(ReadOnlyPropertyKey)(property);
    }

   /**
    * Register a new attached read-only property.
    * Calling this version restricts the property such that it can only  
    * be set via the CherryObject.setValue overload taking the returned key.
    *
    * Params:
    *     name = Name of property
    *     type = Type of the property
    *     ownerType = Type that is registering the property
    *     metadata = Type metadata of the property
    *     validateValueCallback = Provides additional value validation outside automatic type validation
    *
    * Returns:
    *     The registration key; the property itself is exposed via key.property
    */
    static immutable(ReadOnlyPropertyKey) registerAttachedReadOnly(string name, 
														immutable(Rtti) type,
														immutable(RttiClassType) ownerType, 
                                                        PropertyMetadata defaultMetadata = PropertyMetadata.init,
                                                        ValidateValueCallback validateValueCallback = null)
    in {
        assert(name != null && name != "");
        assert(type !is null);
        assert(ownerType !is null);
    }
    body {
        if (!defaultMetadata.changed)
		{
            defaultMetadata = makeDefaultMetadata(type, validateValueCallback, ownerType.name ~ '.' ~ name);
		}

        immutable(Property) property = new immutable(Property)(name, type, ownerType, defaultMetadata, validateValueCallback,
                                                               cast(Flags)(Flags.isAttachedProperty | Flags.isReadOnlyProperty));

        return new immutable(ReadOnlyPropertyKey)(property);
    }

   /**
    * Register a new attached Cherry Property
    *
    * Params:
    *     name = Name of property
    *     type = Type of the property
    *     ownerType = Type that is registering the property
    *     defaultMetadata = Default metadata of the property
    *     validateValueCallback = Provides additional value validation outside automatic type validation
    *
    * Returns:
    *     A new registred immutable Property object
    */
    static immutable(Property) registerAttached(string name, 
                                                immutable(Rtti) type,
												immutable(RttiClassType) ownerType,
                                                PropertyMetadata defaultMetadata = PropertyMetadata.init,
                                                ValidateValueCallback validateValueCallback = null)
    in {
        assert(name != null && name != "");
        assert(type !is null);
        assert(ownerType !is null);
    }
    body {
        return new immutable(Property)(name, type, ownerType, defaultMetadata, validateValueCallback,
                                       Flags.isAttachedProperty);
    }

    /**
    * Get the metadata of this property for a given owner type. 
	* If no metadata was registered for the given owner type, 
	* the metadata of the closest base type is returned. 
	* If no metadata was registered for any base type, the default metadata is returned.
    * 
    * Params:
    *	 ownerType = Type for which to get the metadata
    *
    * Returns:
	*     Metadata of this property for the given owner type
    */
    immutable(PropertyMetadata) getMetadata(immutable(RttiClassType) ownerType) immutable
    {
        return PropertyRegistry.get().getMetadata(_id, ownerType);
    }

   /**
    * Override the metadata of this property for a given owner type.
    * The supplied metadata will be merged with the type's base metadata.
    *
    * Params:
    *  ownerType = Type for which to override the metadata
    *  metadata = Metadata to override. This will be merged with the base metadata of the type.
    */
    void overrideMetadata(immutable(RttiClassType) forType, PropertyMetadata typeMetadata) const
    in {
        assert(forType !is null);
    }
    body {
		if ( !getRtti!CherryObject().isAssignableFrom(forType) )
		{
		    throw new Exception(buildFullName(forType) ~ ": only types derived from CherryObject can override property metadata.");
		}

        if ( typeMetadata.defaultValueWasSet )
		{
		    typeMetadata.defaultValue = typeMetadata.defaultValue.convertedTo(_type);
		    validateDefaultValue(typeMetadata.defaultValue, _type, _onValidateValue, buildFullName(_ownerType));
		}

        // Attached properties may be customized for any host type;
        // only regular properties are restricted to the owner's hierarchy.
        if ( !isAttached && !_ownerType.isAssignableFrom(forType) )
		{
            throw new Exception(buildFullName(_ownerType) ~ ": overriding metadata does not match base metadata type");
		}

        PropertyRegistry.get().overrideMetadata(this, forType, typeMetadata);
    }

   /**
    * Whether the property can hold a value: the type rule in one place, for
    * defaults and assignments alike.
    *
    * An empty Value fits any property: it is not a value of the wrong type but
    * the absence of one, and a property may be left without a value whatever
    * its type.  It is how a layout property says "no size of my own; size me to
    * my content".
    *
    * A property *declared* as Value takes anything, and that is not a hole in
    * the check but the point of the type: Value is what this framework has
    * instead of `object`, so naming it as a property's type is how a property
    * says it holds whatever it is given -- WPF spells the same thing
    * `typeof(object)`, and ContentControl.Content is the reason either exists.
    *
    * That clause comes last so it costs nothing: a property that does fit its
    * value has already returned by then, and what reaches here would otherwise
    * be on its way to an exception.
    *
    * A number may be accepted in another type than the property's own.  It is
    * then kept as the property's type: see Value.convertedTo.
    */
    bool accepts(ref const Value value)
    {
        return fits(_type, value);
    }

   /**
    * What the property is called: exactly what its accessor is called.
    *
    * `width`, not `Width`.  The two used to differ by their first letter, which
    * meant every property had two names and a reader had to know which one was
    * being talked about.  JUICE settles which of them wins: it writes the name
    * straight into an assignment in the D it generates, so the name in markup
    * is the name of the accessor, and a registry that spelled it otherwise
    * would be describing a property nobody can write.
    *
    * Markup looks a property up by this, which is the second reason the two
    * names have to agree: `Grid.row: 1` in a juice file finds what Grid
    * registered under `row`, and would find nothing if the registry spelled it
    * `Row` while the accessor spelled it `row`.  See PropertyRegistry.find and
    * the banner in juice.d.  Nothing else looks anything up by it -- elsewhere
    * it is for diagnostics, and for anything above that wants to say which
    * property it means.
    */
    @property string name() pure const nothrow
    {
        return _name;
    }

    @property immutable(Rtti) type() pure const nothrow
    {
        return _type;
    }

    @property immutable(RttiClassType) ownerType() pure const nothrow
    {
        return _ownerType;
    }

    @property immutable(PropertyMetadata) defaultMetadata() pure const nothrow
    {
        return _defaultMetadata;
    }

    @property ValidateValueCallback onValidateValue() pure const nothrow
    {
        return _onValidateValue;
    }

    @property uint id() pure const nothrow
	{
        return _id;
	}

   /**
    * Whether this property may be set on objects outside its owner's
    * hierarchy, and whether it can only be set through its registration key.
    *
    * Both are settled at registration and cannot change afterwards, so they
    * are fields of the property rather than entries in the registry.  That is
    * not only tidier: isReadOnly is consulted on every setValue, and reading
    * it out of the registry meant reading shared mutable state -- unlocked,
    * while another thread could be appending to the very array it indexes --
    * on the busiest path in the property system.
    */
    @property bool isAttached() pure const nothrow
    {
        return (_flags & Flags.isAttachedProperty) != 0;
    }

    /// ditto
    @property bool isReadOnly() pure const nothrow
	{
        return (_flags & Flags.isReadOnlyProperty) != 0;
	}

protected:
    string buildFullName(immutable(RttiClassType) ownerType) const
    {
        return ownerType.name ~ '.' ~ _name;
    }

    enum Flags : ushort
    {
        isAttachedProperty = 0x0001,
        isReadOnlyProperty = 0x0002,
        isPotentiallyInherited = 0x0004,
		isDefaultValueChanged = 0x0008
    }

private:
	this(string name, 
         immutable(Rtti) type, 
         immutable(RttiClassType) ownerType,
         PropertyMetadata defaultMetadata,
         ValidateValueCallback validateValueCallback,
         Flags flags = cast(Flags) 0)
    {
        _name = name;
        _type = type;
        _ownerType = ownerType;
        _flags = flags;

        string fullName = buildFullName(ownerType);

        // Validate a user-supplied default before the property is added to
        // the registry, so a failed registration stays atomic and the error
        // surfaces at the registration site, not at first use.
        if ( defaultMetadata.defaultValueWasSet() )
        {
            defaultMetadata.defaultValue = defaultMetadata.defaultValue.convertedTo(type);
            validateDefaultValue(defaultMetadata.defaultValue, type, validateValueCallback, fullName);
        }

        if ( !defaultMetadata.defaultValueWasSet() )
		{
            Value defaultValue = makeDefaultValue(type);
			validateDefaultValue(defaultValue, type, validateValueCallback, fullName);
			defaultMetadata.defaultValue = defaultValue;
		}

        _defaultMetadata = cast(immutable PropertyMetadata) defaultMetadata;
        _onValidateValue = validateValueCallback;

        _id = PropertyRegistry.get().add(this, fullName);
    }

    static bool fits(immutable(Rtti) propertyType, ref const Value value)
    {
        return value.empty
            || propertyType.isAssignableFrom(value.typeinfo)
            || propertyType.isSameUnqualifiedType(getRtti!Value());
    }

    static Value makeDefaultValue(immutable(Rtti) propertyType)
    {
        // A property that holds anything starts out holding nothing.  Going by
        // the type's initializer would make that a Value inside a Value, which
        // is something, and does not read as empty.
        if (propertyType.isSameUnqualifiedType(getRtti!Value()))
            return Value.init;

        if (propertyType.type == Rtti.Type.Class ||
			propertyType.type == Rtti.Type.Pointer)
		{
            // What is passed is where the reference lies, and the reference
            // there is null.
            void* nothing = null;
            return Value(propertyType, &nothing);
		}

        if (propertyType.initPtr == null)
		{
            return Value(propertyType, new ubyte[](propertyType.size).ptr);
		}

        return Value(propertyType, propertyType.initPtr[0..propertyType.size].dup.ptr);
    }

    static PropertyMetadata makeDefaultMetadata(immutable(Rtti) propertyType,
	                                            ValidateValueCallback validateValueCallback,
	                                            string propertyName)
    {
        Value defaultValue = makeDefaultValue(propertyType);
		PropertyMetadata defaultMetadata;

		// If a validator is passed in, see if the default value makes sense.
		if ( validateValueCallback != null &&
			 !validateValueCallback(defaultValue) )
		{
			throw new Exception("Failed to create default value for " ~ propertyName ~ " property: validation failed.");
		}

        defaultMetadata.defaultValue = defaultValue;

        return defaultMetadata;
    }

    static void validateDefaultValue(const(Value) defaultValue, 
									 immutable(Rtti) propertyType,
									 ValidateValueCallback validateValueCallback,
									 string propertyName)
	{
        if ( !fits(propertyType, defaultValue) )
		{
            throw new Exception("Failed to assign default value for " ~ propertyName ~ " property: types mismatch.");
		}

        if ( validateValueCallback != null &&
			 !validateValueCallback(defaultValue) )
		{
			throw new Exception("Invalid default value for " ~ propertyName ~ " property.");
		}
	}

    void validateParameters(string name, immutable(Rtti) type, immutable(RttiClassType) ownerType)
	{
	    import std.ascii : isAlpha, isDigit;

	    // Check name
	    assert(isAlpha(name[0]) || name[0] == '_', "Property name must start with 'a'..'z', 'A'..'Z', or '_'");
	    for (size_t i = 1; i < name.length - 1; i++)
	        assert(isAlpha(name[i]) || isDigit(name[i]) || name[i] == '_', "Property name must contain only 'a'..'z', 'A'..'Z', '0'..'9', and '_' symbols");

	    // Check type
        
	}

    uint                  _id;
    Flags                 _flags;
    string                _name;
    Rtti                  _type;
    RttiClassType         _ownerType;
    PropertyMetadata      _defaultMetadata;
    ValidateValueCallback _onValidateValue;
}

final class PropertyRegistry
{
    static PropertyRegistry get()
	{
        if ( !_instantiated )
		{
		    synchronized ( PropertyRegistry.classinfo )
			{
			    if ( !_instance )
                {
                    _instance = new PropertyRegistry;
                }

                _instantiated = true;
            }
        }

        return _instance;
	}

   /**
    * The property a type registered under a name, or null if it registered
    * none by that name.
    *
    * Costs one hash probe: the index it reads is the one registration already
    * builds to refuse duplicates, so nothing new is stored to answer this.
    *
    * **Exactly the type that registered it**, with no walk up the base
    * classes.  Every caller that looks a property up by name has the owner
    * written down beside it -- markup says `Grid.row`, naming both halves --
    * and resolving a name against ancestors would let `Button.width` quietly
    * answer with Element's, hiding a misspelling instead of reporting it.
    *
    * Attached properties are found the same way as any other; they are
    * registered by their owner like the rest.  The caller writes the value
    * with setValue, which is the whole of what an attached property is.
    */
    immutable(Property) find(immutable(RttiClassType) ownerType, string name) const
    in {
        assert(ownerType !is null);
    }
    do {
        synchronized ( PropertyRegistry.classinfo )
        {
            if (auto id = (ownerType.name ~ '.' ~ name) in _propertyByName)
                return _properties[*id].property;

            return null;
        }
    }

protected:
   /*
    * Under the same lock as setFlag.  What is left here -- isPotentiallyInherited
    * and isDefaultValueChanged -- can be set long after registration, by
    * overrideMetadata, and the array being indexed grows under that lock too,
    * so an unguarded read could catch either mid-change.  The two flags that
    * are read on a hot path no longer live here; see Property.isReadOnly.
    */
    bool getFlag(uint propertyId, Property.Flags flag) const
	{
        synchronized ( PropertyRegistry.classinfo )
		{
            return (_properties[propertyId].flags & flag) != 0;
		}
	}

    void setFlag(uint propertyId, Property.Flags flag, bool value)
	{
        synchronized ( PropertyRegistry.classinfo )
		{
            if (value)
            {
                _properties[propertyId].flags |= flag;
            }
            else
            {
                _properties[propertyId].flags &= ~flag;
            }
		}
	}

    uint add(immutable(Property) prop, string fullName)
	{
        uint id;

        synchronized ( PropertyRegistry.classinfo )
		{
            id = cast(uint)(_properties.length);

            if ( id <= uint.max )
		    {
			    if (fullName in _propertyByName)
				    throw new Exception(fullName ~ ": a property with the same name is already registered for this type.");

			    _properties ~= PropertyContainer( property: prop );
			    _propertyByName[fullName] = id;

			    // An attached property says it in its default metadata, which
			    // no override ever announces.
			    if (prop._defaultMetadata.inherits)
			    {
				    _properties[id].flags |= Property.Flags.isPotentiallyInherited;
				    atomicOp!"+="(s_revision, 1);
			    }
		    }
		    else
			    throw new Exception(fullName ~ ": too many properties registered.");
		}

        return id;
	}

    immutable(PropertyMetadata) getMetadata(uint propertyId, immutable(RttiClassType) ownerType) const
	{
        return *findMetadata(propertyId, ownerType);
	}

   /*
    * Where the metadata lives rather than a copy of it.
    *
    * The address stays good for as long as the program runs: an override is
    * written once and never replaced or removed, a table entry does not move
    * when others are added, and the default is a field of the property.
    */
    immutable(PropertyMetadata)* findMetadata(uint propertyId, immutable(RttiClassType) ownerType) const
	{
        immutable(PropertyMetadata)* findRecursive(immutable(RttiClassType) ownerType)
		{
            if (ownerType is null)
                return &_properties[propertyId].property._defaultMetadata;

            if (auto m = (ownerType.name in _properties[propertyId].metadataMap))
                return cast(immutable(PropertyMetadata)*) m;

            return findRecursive(ownerType.baseClass);
		}

        synchronized ( PropertyRegistry.classinfo )
		{
            return findRecursive(ownerType);
		}
	}

    void overrideMetadata(immutable(Property) property, immutable(RttiClassType) forType, PropertyMetadata typeMetadata)
	{
        synchronized ( PropertyRegistry.classinfo )
		{
            if (forType.name in _properties[property.id].metadataMap)
			    throw new Exception(property.buildFullName(forType) ~ ": metadata for this type is already overridden.");

		    typeMetadata.merge(getMetadata(property.id, forType.baseClass));
        
		    _properties[property.id].metadataMap[forType.name] = typeMetadata;
		}

		if (typeMetadata.inherits)
		{
			setFlag(property.id, Property.Flags.isPotentiallyInherited, true);
		}

		if ( typeMetadata.defaultValueWasSet && typeMetadata.defaultValue != property.defaultMetadata.defaultValue )
		{
			setFlag(property.id, Property.Flags.isDefaultValueChanged, true);
		}

		// Last of all: whoever sees the new number finds everything in place.
		atomicOp!"+="(s_revision, 1);
	}

    /// Every property that is inherited by the objects of any class at all.
    immutable(Property)[] findInherited() const
	{
        immutable(Property)[] found;

        synchronized ( PropertyRegistry.classinfo )
		{
            foreach (ref entry; _properties)
                if (entry.flags & Property.Flags.isPotentiallyInherited)
                    found ~= entry.property;
		}

        return found;
	}

private:
    this()
	{
	}

    struct PropertyContainer
    {
        immutable(Property) property;
        PropertyMetadata[string] metadataMap;
        ushort flags;
    }

    __gshared PropertyRegistry _instance;
    static bool                _instantiated;

    // Goes up with every override and with every property that is inherited:
    // the only things that can change an answer already given.
    shared static uint         s_revision;

    ulong[string]              _propertyByName;
    PropertyContainer[]        _properties;
}

/*
 * What a thread has already asked the registry, for one class: a slot for each
 * property, by its id.
 */
private struct MetadataTable
{
    uint                             revision;
    immutable(PropertyMetadata)*[]   slots;
}

// Thread-local, all three.  Every thread with objects of its own keeps its own
// tables, so the busiest path in the framework takes no lock.
private MetadataTable*[const(void)*] s_tables;
private const(void)*                 s_lastClass;
private MetadataTable*               s_lastTable;

/**
 * Whether a class has a property under this name: `width` is one when there is a
 * `widthProperty` beside it.
 *
 * One whose name is a keyword of D is written with an underscore and has none in
 * the other name: `template_`, `templateProperty`.
 */
enum isPropertyOf(T, string name) =
    __traits(compiles, { immutable(Property) p = __traits(getMember, T, keyOf!name); });

/// ditto
private enum keyOf(string name) = (name[$ - 1] == '_' ? name[0 .. $ - 1] : name) ~ "Property";

/// The property a class has under this name.
template propertyOf(T, string name)
{
    @property immutable(Property) propertyOf()
    {
        return __traits(getMember, T, keyOf!name);
    }
}

/// The type of its values, as the class shows them.
alias PropertyTypeOf(T, string name) = typeof(__traits(getMember, T.init, name));

/// Whether it can be assigned as well.
enum isSettableOf(T, string name) = isPropertyOf!(T, name)
    && __traits(compiles, (T control, PropertyTypeOf!(T, name) value) {
        __traits(getMember, control, name) = value;
    });

unittest
{
    import cherry.core.obj : CherryObject;

    static class Named : CherryObject
    {
        static immutable(Property) depthProperty, versionProperty, shutProperty;

        @property int depth() const { return 0; }
        @property void depth(int value) { }
        @property int version_() const { return 0; }
        @property void version_(int value) { }
        @property bool shut() const { return false; }

        int plain;
    }

    static assert(isPropertyOf!(Named, "depth") && isSettableOf!(Named, "depth"));
    static assert(is(PropertyTypeOf!(Named, "depth") == int));
    static assert(isPropertyOf!(Named, "version_") && !isPropertyOf!(Named, "plain"));
    static assert(isPropertyOf!(Named, "shut") && !isSettableOf!(Named, "shut"));
}

/*
 * The metadata of a property for the class an object really is.
 *
 * Every read and every write of a property starts here.  Asked of the registry
 * directly it is several lookups by name under a lock -- one for each class
 * between the object and the metadata -- and that was most of what a read cost.
 *
 * The class met last is remembered on its own, because layout and rendering ask
 * one object for a dozen properties in a row.
 */
package immutable(PropertyMetadata)* metadataFor(immutable(Property) property, const(CherryObject) object)
in {
    assert(property !is null && object !is null);
}
do {
    const type = cast(const(void)*) typeid(object);

    if (s_lastClass !is type)
    {
        auto known = type in s_tables;

        s_lastTable = known ? *known : (s_tables[type] = new MetadataTable);
        s_lastClass = type;
    }

    auto table = s_lastTable;

    // Read before looking anything up: an override that comes in between leaves
    // the table one behind, and it is thrown away the next time.
    immutable revision = atomicLoad(PropertyRegistry.s_revision);

    if (table.revision != revision)
    {
        table.slots = null;
        table.revision = revision;
    }

    immutable id = property.id;

    if (id < table.slots.length && table.slots[id] !is null)
        return table.slots[id];

    if (id >= table.slots.length)
        table.slots.length = id + 1;

    return table.slots[id] = PropertyRegistry.get().findMetadata(id, object.rtti);
}

/*
 * The properties whose value on one object may be the value of others below it.
 *
 * A handful out of all there are, and everything a tree does about inheritance
 * is done for these alone.  Kept per thread like the metadata, and for the same
 * reason: every write asks whether the property is one of them.
 */
private struct InheritedProperties
{
    uint                  revision;
    immutable(Property)[] all;
    bool[]                byId;
}

/// ditto
private InheritedProperties s_inherited;

/// ditto
package immutable(Property)[] inheritedProperties()
{
    immutable revision = atomicLoad(PropertyRegistry.s_revision);

    if (s_inherited.revision != revision)
    {
        s_inherited = InheritedProperties(revision, PropertyRegistry.get().findInherited());

        foreach (property; s_inherited.all)
        {
            if (property.id >= s_inherited.byId.length)
                s_inherited.byId.length = property.id + 1;

            s_inherited.byId[property.id] = true;
        }
    }

    return s_inherited.all;
}

/// ditto
package bool isInherited(immutable(Property) property)
{
    inheritedProperties();
    return property.id < s_inherited.byId.length && s_inherited.byId[property.id];
}

unittest
{
    class Test : CherryObject
	{
        shared static this()
		{
            PropertyMetadata testPropertyMetadata;
            testPropertyMetadata.affectsMeasure = true;

            testProperty = Property.register("test", getRtti!int(), getRtti!Test());
		}

        static immutable(Property) testProperty;
	}

    assert(Test.testProperty !is null);
    
}

unittest
{
    import std.exception : assertThrown;

    static class AttachOwner : CherryObject
    {
    }

    static class ForeignHost : CherryObject
    {
    }

    // A type-mismatched user-supplied default is rejected at registration
    // time, on every registration path.
    PropertyMetadata bad;
    bad.defaultValue = Value("oops");
    assertThrown(Property.register("badDefault", getRtti!int(), getRtti!AttachOwner(), bad));
    assertThrown(Property.registerAttached("badDefault", getRtti!int(), getRtti!AttachOwner(), bad));

    // A failed registration does not reserve the property name.
    PropertyMetadata good;
    good.defaultValue = Value(5);
    auto recovered = Property.register("badDefault", getRtti!int(), getRtti!AttachOwner(), good);
    assert(recovered.defaultMetadata.defaultValue.get!int == 5);

    // An attached property's metadata can be overridden for a host type
    // unrelated to the owner; a regular property still cannot.
    PropertyMetadata baseMeta;
    baseMeta.defaultValue = Value(1);
    auto attached = Property.registerAttached("foreignOverride", getRtti!int(), getRtti!AttachOwner(), baseMeta);
    auto regular  = Property.register("foreignOverride2", getRtti!int(), getRtti!AttachOwner(), baseMeta);

    PropertyMetadata hostMeta;
    hostMeta.defaultValue = Value(42);
    attached.overrideMetadata(getRtti!ForeignHost(), hostMeta);
    assert(attached.getMetadata(getRtti!ForeignHost()).defaultValue.get!int == 42);
    assert(attached.getMetadata(getRtti!AttachOwner()).defaultValue.get!int == 1);

    PropertyMetadata hostMeta2;
    hostMeta2.defaultValue = Value(42);
    assertThrown(regular.overrideMetadata(getRtti!ForeignHost(), hostMeta2));
}

unittest
{
    import std.exception : assertThrown;

    static class Secured : CherryObject
    {
    }

    PropertyMetadata meta;
    meta.defaultValue = Value(1);

    auto key = Property.registerReadOnly("locked", getRtti!int(), getRtti!Secured(), meta);
    auto lockedProperty = key.property;
    assert(lockedProperty.isReadOnly);
    assert(!lockedProperty.isAttached);

    // Registration settles both, and nothing can move them afterwards: they
    // are fields of the property.  Which is also why asking is pure and
    // nothrow -- setValue asks on every single write, and it used to have to
    // read shared mutable state to find out.
    auto plain = Property.register("open", getRtti!int(), getRtti!Secured());
    assert(!plain.isReadOnly);
    assert(!plain.isAttached);

    static assert(__traits(compiles, (immutable(Property) p) pure nothrow => p.isReadOnly));
    static assert(__traits(compiles, (immutable(Property) p) pure nothrow => p.isAttached));

    auto obj = new Secured;

    // The public setter rejects a read-only property...
    assertThrown(obj.setValue(lockedProperty, Value(5)));
    assert(obj.getValue(lockedProperty).get!int == 1);

    // ...while possession of the key is the write permission.
    obj.setValue(key, Value(5));
    assert(obj.getValue(lockedProperty).get!int == 5);

    // Attached read-only: the owner's key sets the value on foreign hosts.
    auto attachedKey = Property.registerAttachedReadOnly("lockedAttached", getRtti!int(), getRtti!Secured(), meta);
    assert(attachedKey.property.isReadOnly);
    assert(attachedKey.property.isAttached);

    auto host = new CherryObject;
    assertThrown(host.setValue(attachedKey.property, Value(7)));
    host.setValue(attachedKey, Value(7));
    assert(host.getValue(attachedKey.property).get!int == 7);
}

unittest
{
    // A property that holds an object and names no default starts out null.
    // Registering one used to crash the program.
    static class Holder : CherryObject
    {
    }

    static class Held
    {
    }

    auto heldProperty = Property.register("held", getRtti!Held(), getRtti!Holder());

    auto holder = new Holder;
    assert(holder.getValue(heldProperty).get!Held is null);

    auto held = new Held;
    holder.setValue(heldProperty, Value(held));
    assert(holder.getValue(heldProperty).get!Held is held);

    // And one that holds anything starts out holding nothing, and may be given
    // a default of any type.
    auto anyProperty = Property.register("any", getRtti!Value(), getRtti!Holder());
    assert(holder.getValue(anyProperty).empty);

    PropertyMetadata wordMeta;
    wordMeta.defaultValue = Value("word");

    auto wordProperty = Property.register("word", getRtti!Value(), getRtti!Holder(), wordMeta);
    assert(holder.getValue(wordProperty).get!string == "word");
}

unittest
{
    // A number is kept in the type the property was declared with, wherever it
    // comes from.
    static class Scale : CherryObject
    {
    }

    static class FineScale : Scale
    {
    }

    PropertyMetadata meta;
    meta.defaultValue = Value(2);

    auto stepProperty = Property.register("step", getRtti!float(), getRtti!Scale(), meta);
    assert(stepProperty.defaultMetadata.defaultValue.typeinfo is getRtti!float);

    PropertyMetadata fineMeta;
    fineMeta.defaultValue = Value(1);
    stepProperty.overrideMetadata(getRtti!FineScale(), fineMeta);

    assert((new Scale).getValue(stepProperty).get!float == 2.0f);
    assert((new FineScale).getValue(stepProperty).get!float == 1.0f);

    auto scale = new Scale;
    scale.setValue(stepProperty, Value(100));

    auto stored = scale.getValue(stepProperty);
    assert(stored.typeinfo is getRtti!float && stored.get!float == 100.0f);
}

unittest
{
    // Overriding metadata is heard by classes whose answer is already cached,
    // the class itself and the ones below it.
    static class Shelf : CherryObject
    {
    }

    static class LowShelf : Shelf
    {
    }

    PropertyMetadata meta;
    meta.defaultValue = Value(10);
    auto depthProperty = Property.register("depth", getRtti!int(), getRtti!Shelf(), meta);

    auto shelf = new Shelf;
    auto low = new LowShelf;
    assert(shelf.getValue(depthProperty).get!int == 10);
    assert(low.getValue(depthProperty).get!int == 10);

    PropertyMetadata lowMeta;
    lowMeta.defaultValue = Value(20);
    depthProperty.overrideMetadata(getRtti!LowShelf(), lowMeta);

    assert(low.getValue(depthProperty).get!int == 20);
    assert(shelf.getValue(depthProperty).get!int == 10);

    // The same one each time, not a copy.
    assert(metadataFor(depthProperty, low) is metadataFor(depthProperty, new LowShelf));
}

unittest
{
    // Which properties are inherited is known however they came to be: in the
    // metadata of the class that registers one, in the default metadata of an
    // attached one, or in an override made later.
    static class Branch : CherryObject
    {
    }

    PropertyMetadata inheriting;
    inheriting.inherits = true;

    auto plain = Property.register("plainOne", getRtti!int(), getRtti!Branch());
    auto owned = Property.register("ownedOne", getRtti!int(), getRtti!Branch(), inheriting);
    auto attached = Property.registerAttached("attachedOne", getRtti!int(), getRtti!Branch(), inheriting);

    assert(!isInherited(plain) && isInherited(owned) && isInherited(attached));

    static class Twig : Branch
    {
    }

    plain.overrideMetadata(getRtti!Twig(), inheriting);
    assert(isInherited(plain));

    size_t listed;
    foreach (property; inheritedProperties())
        if (property is plain || property is owned || property is attached)
            ++listed;

    assert(listed == 3, "each of them once");
}
