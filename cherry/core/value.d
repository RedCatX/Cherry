module cherry.core.value;

import cherry.core.rtti;
import std.traits;

class ValueTypeMismatchException : Exception
{
    this(immutable(Rtti) expected, immutable(Rtti) got)
    {
        super("Cannot convert " ~ expected.toString()
              ~ " value to a " ~ got.toString());
    }
}

/**
 * This exception is thrown when you attempt to use an empty Value with
 * varargs.
 */
class ValueVoidVarargException : Exception
{
    this()
    {
        super("cannot use Value containing a void with varargs");
    }
}

template returnT(T)
{
    static if( __traits(isStaticArray, T) )
        alias typeof(T.dup) returnT;
    else
        alias T returnT;
}

private struct ValueStorage
{
    union
    {
       /*
        * Contains heap-allocated storage for values which are too large
        * to fit into the Value directly.
        */
        void[] heap;

       /*
        * Used to store arrays directly.  Note that this is NOT an actual
        * array; using a void[] causes the length to change, which screws
        * up the ptr() property.
        *
        * WARNING: this structure MUST match the ABI for arrays for this
        * platform.  AFAIK, all compilers implement arrays this way.
        * There needs to be a case in the unit test to ensure this.
        */
        struct Array
        {
            size_t length;
            const(void)* ptr;
        }
        Array array;

        // Used to simplify dealing with objects.
        Object obj;

        // Used to address storage as an array.
        ubyte[array.sizeof] data;
    }

   /*
    * This is used to set the array structure safely.  We're essentially
    * just ensuring that if a garbage collection happens mid-assign, we
    * don't accidentally mark bits of memory we shouldn't.
    *
    * Of course, the compiler could always re-order the length and ptr
    * assignment.  Oh well.
    */
    void setArray(const(void)* ptr, size_t length)
    {
        array.length = 0;
        array.ptr = ptr;
        array.length = length;
    }
}

/*
 * A number out of a Value, whatever type it was stored as.
 *
 * What makes 1, 1L and 1.0f one number: they are read into this and compared
 * here, not byte by byte.  An integer keeps all of its 64 bits rather than
 * going through a floating type, and one that is not negative is always kept
 * as unsigned, so that two integers compare without asking which of them was
 * signed.
 */
private struct Number
{
    enum Kind { negative, unsigned, floating }

    this(long value) pure nothrow @nogc
    {
        kind = value < 0 ? Kind.negative : Kind.unsigned;
        integer = cast(ulong) value;
    }

    this(ulong value) pure nothrow @nogc
    {
        kind = Kind.unsigned;
        integer = value;
    }

    this(real value) pure nothrow @nogc
    {
        kind = Kind.floating;
        floating = value;
    }

    /// The number as D's own conversion to T would give it.
    T to(T)() const pure nothrow @nogc
    {
        final switch (kind)
        {
            case Kind.negative: return cast(T) cast(long) integer;
            case Kind.unsigned: return cast(T) integer;
            case Kind.floating: return cast(T) floating;
        }
    }

   /*
    * Which of two numbers is greater, by magnitude.
    *
    * An integer against a floating number is compared as real, which with DMD
    * has 64 bits of mantissa and holds every long, ulong and double exactly.
    * Two rules depart from IEEE, both for the same reason: a Value is compared
    * to decide whether something changed and to find it again in a container,
    * and neither survives a value that is not equal to itself.
    *
    *   - NaN equals NaN.  Otherwise a property set to NaN would report a
    *     change on every assignment for as long as the program ran, and a
    *     Value could be put into a container and never found.
    *   - -0.0 equals 0.0, which is what IEEE says and what the bytes deny.
    *
    * .NET settled on the same two for Equals and CompareTo, and for the same
    * reasons.  Comparing a Value against a bare float still answers as that
    * float's own == would, which is IEEE: that asks a different question, about
    * a number rather than about a stored value.
    */
    static int compare(Number a, Number b) pure nothrow @nogc
    {
        if (a.kind != Kind.floating && b.kind != Kind.floating)
        {
            if (a.kind != b.kind)
                return a.kind == Kind.negative ? -1 : 1;

            // Two negative numbers keep their order as raw bits: the greater
            // one is the one nearer to all ones, which is -1.
            return a.integer < b.integer ? -1 : (a.integer > b.integer ? 1 : 0);
        }

        immutable x = a.to!real;
        immutable y = b.to!real;

        if (x < y)
            return -1;
        if (x > y)
            return 1;
        if (x == y)
            return 0;   // including -0.0 against 0.0

        // What is left involves a NaN.  Placing every NaN before every number
        // is arbitrary, but it is total, which is what a sorted container
        // needs -- and two NaNs come out equal.  `x != x` is the NaN test,
        // without reaching for std.math.
        immutable xIsNaN = x != x;
        immutable yIsNaN = y != y;

        if (xIsNaN && yIsNaN)
            return 0;

        return xIsNaN ? -1 : 1;
    }

   /*
    * Equal numbers hash alike whatever type they came from, so every one of
    * them goes through the same double, with -0.0 taken for 0.0 and every NaN
    * for one.  Narrowing can only make two unequal numbers collide, which a
    * hash is allowed to do; it can never split two equal ones.
    */
    hash_t toHash() const pure nothrow @nogc
    {
        import core.internal.hash : hashOf;

        immutable value = to!double;

        if (value != value)
            return hashOf(double.nan);

        return hashOf(value == 0 ? 0.0 : value);
    }

    Kind kind;

    union
    {
        ulong integer;
        real  floating;
    }
}

struct Value
{
    /*this(T)(ref return scope T other)
    {
        opAssign(other);
    }

    this(ref return scope const Value other) 
    {
        _typeinfo = cast(Rtti)(other._typeinfo);
        _value = cast(ValueStorage)(other._value);
    }*/

    static Value opCall(T)(T value)
    {
        Value v;
        
        static if (__traits(isStaticArray, T))
            v = value.dup;
        else
            v = value;

        return v;
    }

    static Value opCall(immutable(Rtti) type, void* ptr)
    {
        Value v;
        Value.fromPtr(type, ptr, v);
        return v;
    }

    Value opAssign(T)(auto ref T value)
    {
        static if (__traits(isStaticArray, T))
        {
            return (this = value.dup);
        }
        else static if (is(Unqual!T == Value))
        {
            _typeinfo = cast(Rtti) value._typeinfo;
            _value = cast(ValueStorage) value._value;
            return this;
        }
        else
        {
            _typeinfo = cast(Rtti)(getRtti!(StoredType!T));

            static if (isDynamicArray!T)
            {
                _value.setArray(value.ptr, value.length);
            }
            else static if ( is(T == class) || is(T == interface) )
            {
                _value.obj = cast(Object) value;
            }
            else
            {
                /*
                * If the value is small enough to fit in the storage
                * available, do so.  If it isn't, then make a heap copy.
                *
                * Obviously, this pretty clearly breaks value semantics for
                * large values, but without a postblit operator, there's not
                * much we can do.  :(
                */
                if ( T.sizeof <= this._value.data.length )
                {
                    // Copy into storage
                    _value.data[0 .. T.sizeof] =
                        (cast(ubyte*)&value)[0 .. T.sizeof];
                }
                else
                {
                    // Store in heap
                    _value.heap = heapCopy(&value, T.sizeof, hasIndirections!T);
                }
            }

            return this;
        }
    }

   /**
    * The type of the stored value.
    *
    * A Value that never had anything stored in it holds a null `_typeinfo`,
    * which reads as void here.  The empty state must not be spelled out as a
    * field initialiser: `getRtti!void` would then be evaluated during CTFE and
    * the resulting Rtti instance emitted into `Value.init` as a compiler-named
    * static literal, which the linker cannot share between object modules.
    * See the note above `_typeinfo`.
    */
    @property immutable(Rtti) typeinfo() const
    {
        if (_typeinfo is null)
            return getRtti!void;

        return cast(immutable(Rtti)) _typeinfo;
    }

   /**
    * Determines whether the Value has an assigned value or not.
    *
    * Returns:
    *  true if the Value does not contain a value, false otherwise.
    */
    @property bool empty() const
    {
        return typeinfo.type == Rtti.Type.Void;
    }

   /**
    * This can be used to retrieve a pointer to the stored value.
    */
    @property void* ptr()
    {
        if (typeinfo.size <= _value.sizeof)
            return &_value;
        else
            return _value.heap.ptr;
    }

   /**
    * Clears the Value, returning it to an empty state.
    */
    void clear()
    {
        _typeinfo = null;
        _value = _value.init;
    }

    /**
     * The type a Value records for the copy it took of a T.
     *
     * A Value is a copy, and a qualifier on something through which nothing is
     * reachable does not survive one: the bytes belong to the Value now and
     * nobody else can see them, so there is no promise left to keep.  An
     * immutable float is recorded as a float -- which is what makes
     * `Value(someImmutableFloat)` assignable to a property of type float, the
     * same way the plain assignment is legal in D.
     *
     * Anything that reaches further keeps its qualifier, because what was
     * copied is the handle and the promise is about what lies on the other
     * end: a string stays immutable(char)[], distinct from char[].
     */
    template StoredType(T)
    {
        static if (hasIndirections!T)
            alias StoredType = T;
        else
            alias StoredType = Unqualified!T;
    }

   /**
    * The stored value as an S.
    *
    * Throws ValueTypeMismatchException unless what is stored may be assigned to
    * an S.  A number of another type is converted the way the assignment would
    * convert it in D: an int read as a float is that number, not its bytes.
    */
    @property returnT!(S) get(S)() const
    {
        alias returnT!(S) T;

        auto ti = getRtti!T;

        // The very type it was stored as, which is nearly always the case.
        if (ti !is typeinfo)
        {
            if (!ti.isAssignableFrom(typeinfo))
                throw new ValueTypeMismatchException(typeinfo, ti);

            // An enum takes nothing but itself, so its bytes are already right.
            static if (__traits(isArithmetic, T) && !is(T == enum))
                return number.to!T;
        }

        static if ( is(T == U[], U) )
        {
            return (cast(U*) _value.array.ptr) [0.._value.array.length];
        }
        else static if( is(T == class) || is(T == interface) )
        {
            return cast(T) _value.obj;
        }
        else
        {
            static if( T.sizeof <= _value.data.length )
            {
                T result;
                (cast(ubyte*)&result)[0..T.sizeof] = _value.data[0..T.sizeof];
                return result;
            }
            else
            {
                T result;
                (cast(ubyte*)&result)[0..T.sizeof] = (cast(ubyte[])_value.heap)[0..T.sizeof];
                return result;
            }
        }
    }

    /**
    * The following operator overloads are defined for the sake of
    * convenience.  It is important to understand that they do not allow you
    * to use a Variant as both the left-hand and right-hand sides of an
    * expression.  One side of the operator must be a concrete type in order
    * for the Variant to know what code to generate.
    */
    auto opBinary(immutable(char)[] op, T)(T rhs)
    {
        mixin("return get!(T) " ~ op ~ " rhs;");
    }

    auto opBinaryRight(immutable(char)[] op, T)(T lhs)
    {
        mixin("return lhs " ~ op ~ " get!(T);");
    }

    Value opOpAssign(immutable(char)[] op, T)(T value)
    {
        mixin("return (this = get!(T) " ~ op ~ " value);");
    }

   /**
    * The same value, held as the given type holds it: an int asked for as a
    * float becomes that float.
    *
    * Only numbers change, and only for a type they may be assigned to; anything
    * else comes back as it is.  This is get with the type known at run time,
    * and what a property uses to keep its value in the type it was declared
    * with.
    */
    Value convertedTo(immutable(Rtti) type) const
    {
        auto result = Value(this);

        immutable toInteger = type.type == Rtti.Type.Integer;
        immutable toFloat = type.type == Rtti.Type.Float;

        if (type is typeinfo || !(toInteger || toFloat) || !isArithmetic
            || !type.isAssignableFrom(typeinfo))
        {
            return result;
        }

        immutable value = number;

        result._typeinfo = cast(Rtti) type;
        result._value = ValueStorage.init;

        // On Win32 a real does not fit into the storage.
        if (type.size > result._value.data.length)
            result._value.heap = new ubyte[type.size];

        auto p = result.ptr;

        if (toFloat)
        {
            switch (type.size)
            {
                case 4:  *cast(float*) p = value.to!float; break;
                case 8:  *cast(double*) p = value.to!double; break;
                default: *cast(real*) p = value.to!real; break;
            }
        }
        else if (type.isSameUnqualifiedType(getRtti!bool))
        {
            *cast(bool*) p = value.to!bool;
        }
        else
        {
            // Signed or not makes no difference to the bits that are kept.
            switch (type.size)
            {
                case 1:  *cast(ubyte*) p = value.to!ubyte; break;
                case 2:  *cast(ushort*) p = value.to!ushort; break;
                case 4:  *cast(uint*) p = value.to!uint; break;
                default: *cast(ulong*) p = value.to!ulong; break;
            }
        }

        return result;
    }

   /**
    * Equality.  Two numbers are equal when they are the same number, whatever
    * types they are stored as: Value(1) == Value(1.0f), and Value(1) == 1.0f.
    * Otherwise the types have to agree.  See Rtti.isNumeric for what counts as
    * a number; bool, characters and enums do not.
    */
    bool opEquals(R)(auto ref const R rhs) const
    {
        static if (is(Unqual!R == Value))
            return valueEquals(rhs);
        else
        {
            static if (isNumeric!R && !is(R == enum))
            {
                if (typeinfo.isNumeric)
                {
                    // A bare NaN equals nothing, itself included.
                    static if (__traits(isFloating, R))
                        if (rhs != rhs)
                            return false;

                    return Number.compare(number, numberOf(rhs)) == 0;
                }
            }

            return get!(Unqual!R) == rhs;
        }
    }

   /**
    * Ordering.  Defined between two numbers of any types, NaN coming before
    * every one of them, and against a concrete type the stored value may be
    * read as.  Comparing Values that are not numbers and whose types differ
    * throws ValueTypeMismatchException.
    */
    int opCmp(R)(auto ref const R rhs) const
    {
        static if (is(Unqual!R == Value))
            return valueCompare(rhs);
        else
        {
            static if (isNumeric!R && !is(R == enum))
            {
                if (typeinfo.isNumeric)
                    return Number.compare(number, numberOf(rhs));
            }

            auto lhs = get!(Unqual!R);
            return lhs < rhs ? -1 : (lhs > rhs ? 1 : 0);
        }
    }

   /**
    * What is stored, in words: a text as it is, a number or a character written
    * out, a member of an enum by its name, an object as it describes itself.
    *
    * An empty Value gives an empty string.  Of anything else no more can be said
    * than what type it is.
    */
    string toString() const
    {
        import std.conv : text, to;

        auto ti = typeinfo;

        final switch (ti.type)
        {
            case Rtti.Type.Null:
            case Rtti.Type.Void:
                return null;

            case Rtti.Type.Integer:
                if (ti.isNumeric)
                    return number.kind == Number.Kind.negative
                        ? text(readSigned()) : text(number.to!ulong);
                if (ti.isSameUnqualifiedType(getRtti!bool))
                    return get!bool ? "true" : "false";

                return text(cast(dchar) readUnsigned());

            case Rtti.Type.Float:
                return ti.size == 4 ? text(cast(float) readFloat()) : text(cast(double) readFloat());

            case Rtti.Type.Enum:
                auto members = cast(immutable(RttiEnumType)) ti;

                foreach (i, name; members.names)
                    if ((cast(const(ubyte)*) members.values[i])[0 .. ti.size] == rawBytes())
                        return name;

                return isArithmetic ? number.to!long.to!string : ti.toString();

            case Rtti.Type.DynamicArray:
                auto element = (cast(immutable(RttiArrayType)) ti).elementType;

                if (element.isSameUnqualifiedType(getRtti!char))
                    return (cast(const(char)[]) arrayBytes()).idup;
                if (element.isSameUnqualifiedType(getRtti!wchar))
                    return (cast(const(wchar)[]) arrayBytes()).to!string;
                if (element.isSameUnqualifiedType(getRtti!dchar))
                    return (cast(const(dchar)[]) arrayBytes()).to!string;

                return ti.toString();

            case Rtti.Type.Class:
                auto o = cast(Object) _value.obj;
                return o is null ? null : o.toString();

            case Rtti.Type.StaticArray:
            case Rtti.Type.AssociativeArray:
            case Rtti.Type.Struct:
            case Rtti.Type.Function:
            case Rtti.Type.Pointer:
                return ti.toString();
        }
    }

    hash_t toHash() const
    {
        import core.internal.hash : hashOf;

        // Equal numbers of different types have to hash alike.
        if (typeinfo.isNumeric)
            return number.toHash();

        final switch (typeinfo.type)
        {
            case Rtti.Type.Null:
            case Rtti.Type.Void:
                return 0;

            case Rtti.Type.Integer:     // bool and the characters
            case Rtti.Type.Float:       // answered above
            case Rtti.Type.Enum:
            case Rtti.Type.Struct:
            case Rtti.Type.Pointer:
            case Rtti.Type.Function:
                return hashOf(rawBytes());

            case Rtti.Type.StaticArray:
                return hashOf((cast(const(ubyte)[]) _value.heap)[0 .. typeinfo.size]);

            case Rtti.Type.DynamicArray:
                return hashOf(arrayBytes());

            case Rtti.Type.AssociativeArray:
                return hashOf(rawBytes());

            case Rtti.Type.Class:
                auto o = cast(Object) _value.obj;
                return o ? o.toHash() : 0;
        }
    }
private:
   /*
    * Null means void -- an empty Value.  It is deliberately not initialised to
    * `getRtti!void` here: a field initialiser is evaluated during CTFE, and the
    * Rtti instance CTFE builds would be baked into `Value.init` as static data
    * under a compiler-chosen name with internal linkage.  Every object module
    * that needs `Value.init` then refers to that name while only one module
    * defines it, and not for export -- which is what made linking against a
    * cherry static library fail with `LNK2001: unresolved external symbol
    * internal`.  Reading the type through `typeinfo` also means an empty Value
    * shares the one memoised void Rtti instead of carrying a CTFE-made copy.
    */
    Rtti _typeinfo;
    ValueStorage _value;

   /*
    * Copies a value that does not fit into the storage.
    *
    * The memory is asked for directly and not as an array of bytes: the garbage
    * collector does not look for references in one of those, and would free what
    * the value refers to while it is still held here.
    */
    static void[] heapCopy(const(void)* value, size_t size, bool hasReferences = true)
    {
        import core.memory : GC;

        auto copy = GC.malloc(size, hasReferences ? 0 : GC.BlkAttr.NO_SCAN)[0 .. size];
        copy[] = value[0 .. size];
        return copy;
    }

   /*
    * Returns a view over the raw storage bytes of a directly-stored value
    * (small values live inline; larger ones live on the heap).
    */
    const(ubyte)[] rawBytes() const return
    {
        immutable sz = typeinfo.size;
        if (sz <= _value.data.length)
            return _value.data[0 .. sz];
        return (cast(const(ubyte)[]) _value.heap)[0 .. sz];
    }

   /*
    * Returns a view over the element bytes of a stored dynamic array.
    */
    const(ubyte)[] arrayBytes() const
    {
        auto at = cast(immutable(RttiArrayType)) typeinfo;
        immutable byteLen = _value.array.length * at.elementType.size;
        return (cast(const(ubyte)*) _value.array.ptr)[0 .. byteLen];
    }

    long readSigned() const
    {
        auto p = rawBytes().ptr;
        switch (typeinfo.size)
        {
            case 1:  return *cast(const(byte)*) p;
            case 2:  return *cast(const(short)*) p;
            case 4:  return *cast(const(int)*) p;
            case 8:  return *cast(const(long)*) p;
            default: return 0;
        }
    }

    ulong readUnsigned() const
    {
        auto p = rawBytes().ptr;
        switch (typeinfo.size)
        {
            case 1:  return *cast(const(ubyte)*) p;
            case 2:  return *cast(const(ushort)*) p;
            case 4:  return *cast(const(uint)*) p;
            case 8:  return *cast(const(ulong)*) p;
            default: return 0;
        }
    }

   /*
    * Read as real, which holds a float, a double and a real without losing
    * anything.  Reading a real as a double used to round it, so two values
    * that differ past the 53rd bit compared equal.
    */
    real readFloat() const
    {
        auto p = rawBytes().ptr;
        switch (typeinfo.size)
        {
            case 4:  return *cast(const(float)*) p;
            case 8:  return *cast(const(double)*) p;
            default: return *cast(const(real)*) p;
        }
    }

   /*
    * Whether what is stored can be read as a number at all: the numbers proper,
    * and what D converts to one -- bool, a character, an enum made of either.
    */
    @property bool isArithmetic() const
    {
        immutable type = storageType.type;
        return type == Rtti.Type.Integer || type == Rtti.Type.Float;
    }

   /// The stored type, or for an enum the type its members are made of.
    @property immutable(Rtti) storageType() const
    {
        auto ti = typeinfo;
        return ti.type == Rtti.Type.Enum
            ? (cast(immutable(RttiEnumType)) ti).innerType
            : ti;
    }

    /// What is stored, as a number.  Only for a value that isArithmetic.
    @property Number number() const
    {
        auto ti = storageType;

        if (ti.type == Rtti.Type.Float)
            return Number(readFloat());

        assert(ti.type == Rtti.Type.Integer, "not a number: " ~ typeinfo.toString());

        return (cast(immutable(RttiIntegerType)) ti).signed
            ? Number(readSigned())
            : Number(readUnsigned());
    }

    /// ditto, for a number at hand.
    static Number numberOf(R)(const R value)
    {
        static if (__traits(isFloating, R))
            return Number(cast(real) value);
        else static if (isSigned!R)
            return Number(cast(long) value);
        else
            return Number(cast(ulong) value);
    }

   /*
    * Type-dispatched equality between two Values.
    */
    bool valueEquals(ref const Value other) const
    {
        immutable numeric = typeinfo.isNumeric;

        // Not `'a' == 97`, nor `true == 1`: if those held, 97 and 'a' would be
        // one value to a property that shows whatever it is given.
        if (numeric != other.typeinfo.isNumeric)
            return false;

        if (numeric)
            return Number.compare(number, other.number) == 0;

        if (!typeinfo.isSameType(other.typeinfo))
            return false;

        final switch (typeinfo.type)
        {
            case Rtti.Type.Null:
            case Rtti.Type.Void:
                return true;

            case Rtti.Type.Integer:     // bool and the characters
            case Rtti.Type.Float:       // answered above
            case Rtti.Type.Enum:
            case Rtti.Type.Struct:
            case Rtti.Type.Pointer:
            case Rtti.Type.Function:
                return rawBytes() == other.rawBytes();

            case Rtti.Type.StaticArray:
                return (cast(const(ubyte)[]) _value.heap)[0 .. typeinfo.size]
                    == (cast(const(ubyte)[]) other._value.heap)[0 .. other.typeinfo.size];

            case Rtti.Type.DynamicArray:
                return arrayBytes() == other.arrayBytes();

            case Rtti.Type.AssociativeArray:
                // TODO: Implement structural (order-independent) equality for
                // associative arrays.  Until then an AA-typed Value compares
                // unequal even to itself, so it must not be used as an
                // associative-array key.  valueCompare and toHash share this
                // limitation.
                return false;

            case Rtti.Type.Class:
                return cast(const(void)*) _value.obj is cast(const(void)*) other._value.obj;
        }
    }

   /*
    * Type-dispatched ordering between two Values.  Numbers are ordered by
    * magnitude, bool and the characters by their code; other same-typed values
    * report equal-or-unordered.
    */
    int valueCompare(ref const Value other) const
    {
        immutable numeric = typeinfo.isNumeric;

        if (numeric != other.typeinfo.isNumeric
            || (!numeric && !typeinfo.isSameType(other.typeinfo)))
        {
            throw new ValueTypeMismatchException(typeinfo, other.typeinfo);
        }

        if (numeric || typeinfo.type == Rtti.Type.Integer)
            return Number.compare(number, other.number);

        return valueEquals(other) ? 0 : -1;
    }

   /*
    * Creates a Value using a given TypeInfo and a void*.  Returns the
    * given pointer adjusted for the next vararg.
    */
    static void* fromPtr(immutable(Rtti) typeinfo, void* ptr, out Value r)
    {
       /*
        * This function basically duplicates the functionality of
        * opAssign, except that we can't generate code based on the
        * type of the data we're storing.
        */

        if ( typeinfo.type == Rtti.Type.Null ||
			 typeinfo.type == Rtti.Type.Void )
		{
            throw new ValueVoidVarargException;
		}

        r._typeinfo = cast(Rtti)(typeinfo);

        if ( typeinfo.type == Rtti.Type.StaticArray )
        {
           /*
            * Static arrays are passed by-value; for example, if type is
            * typeid(int[4]), then ptr is a pointer to 16 bytes of memory
            * (four 32-bit integers).
            *
            * It's possible that the memory being pointed to is on the
            * stack, so we need to copy it before storing it.  type.tsize
            * tells us exactly how many bytes we need to copy.
            *
            * Sadly, we can't directly construct the dynamic array version
            * of type.  We'll store the static array type and cope with it
            * in isImplicitly(S) and get(S).
            */
            r._value.heap = heapCopy(ptr, typeinfo.size);
        }
        else
        {
            if ( typeinfo.type == Rtti.Type.Class )
            {
               /*
                * We have to call into the core runtime to turn this pointer
                * into an actual Object reference.
                */
                r._value.obj = cast(Object)(*cast(void**)ptr);
            }
            else
            {
                if ( typeinfo.size <= this._value.data.length )
                {
                    // Copy into storage
                    r._value.data[0 .. typeinfo.size] =
                        (cast(ubyte*)ptr)[0 .. typeinfo.size];
                }
                else
                {
                    // Store in heap
                    r._value.heap = heapCopy(ptr, typeinfo.size);
                }
            }
        }

        // Compute the "advanced" pointer.
        return ptr + ( (typeinfo.size + size_t.sizeof-1) & ~(size_t.sizeof-1) );
    }
}

/*
 * Compiler ABI tests
 */
unittest {
    {
        int[2] a;
        void[] b = a;
        int[]  c = cast(int[]) b;
        assert( b.length == 2*int.sizeof );
        assert( c.length == a.length );
    }
    {
        struct A { size_t l; void* p; }
        const(char)[] b = "123";
        A a = *cast(A*)(&b);

        assert( a.l == b.length );
        assert( a.p == b.ptr );
    }
}

unittest
{
    Value v;
    assert( v.typeinfo == getRtti!void, v.typeinfo.toString() );
    assert( v.empty, v.typeinfo.toString() );

    // Test basic integer storage and implicit casting support
    v = 42;
    assert( v.typeinfo == getRtti!int, v.typeinfo.toString() );
    assert( v.get!(int) == 42 );
    assert( v.get!(long) == 42L );
    assert( v.get!(ulong) == 42uL );

    // Test clearing
    v.clear();
    assert( v.typeinfo == getRtti!void, v.typeinfo.toString() );
    assert( v.empty, v.typeinfo.toString() );

    // Test strings
    v = "Hello, World!"c;
    assert( v.typeinfo == getRtti!(immutable(char)[]), v.typeinfo.toString() );
    assert( v.get!(immutable(char)[]) == "Hello, World!" );

    // Test array storage
    v = [1,2,3,4,5];
    assert( v.typeinfo == getRtti!(int[]), v.typeinfo.toString() );
    assert( v.get!(int[]) == [1,2,3,4,5] );

    // Make sure arrays are correctly stored so that .ptr works.
    {
        int[] a = [1,2,3,4,5];
        v = a;
        auto b = *cast(int[]*)(v.ptr);

        assert( a.ptr == b.ptr );
        assert( a.length == b.length );
    }

    // Test pointer storage
    v = &v;
    assert( v.typeinfo == getRtti!(Value*), v.typeinfo.toString() );
    assert( v.get!(Value*) == &v );

    // Test object storage
    {
        scope o = new Object;
        v = o;
        assert( v.typeinfo == getRtti!(Object), v.typeinfo.toString() );
        assert( v.get!(Object) is o );
    }

    // Test interface support
    {
        interface A {}
        interface B : A {}
        class C : B {}
        class D : C {}

        D a = new D;
        Value v2 = a;
        B b = v2.get!(B);
        C c = v2.get!(C);
        D d = v2.get!(D);
    }

    // Test doubles and implicit casting
    v = 3.1413;
    assert( v.typeinfo == getRtti!(double), v.typeinfo.toString() );
    assert( v.get!(double) == 3.1413 );

    // Test storage transitivity
    auto u = Value(v);
    assert( u.typeinfo == getRtti!(double), u.typeinfo.toString() );
    assert( u.get!(double) == 3.1413 );

    // Test operators
    v = 38;
    assert( v + 4 == 42 );
    assert( 4 + v == 42 );
    assert( v - 4 == 34 );
    assert( 4 - v == -34 );
    assert( v * 2 == 76 );
    assert( 2 * v == 76 );
    assert( v / 2 == 19 );
    assert( 2 / v == 0 );
    assert( v % 2 == 0 );
    assert( 2 % v == 2 );
    assert( (v & 6) == 6 );
    assert( (6 & v) == 6 );
    assert( (v | 9) == 47 );
    assert( (9 | v) == 47 );
    assert( (v ^ 5) == 35 );
    assert( (5 ^ v) == 35 );
    assert( v << 1 == 76 );
    assert( 1 << Value(2) == 4 );
    assert( v >> 1 == 19 );
    assert( 4 >> Value(2) == 1 );

    assert( Value("abc") ~ "def" == "abcdef" );
    assert( "abc" ~ Value("def") == "abcdef" );

    // Test op= operators
    v = 38; v += 4; assert( v == 42 );
    v = 38; v -= 4; assert( v == 34 );
    v = 38; v *= 2; assert( v == 76 );
    v = 38; v /= 2; assert( v == 19 );
    v = 38; v %= 2; assert( v == 0 );
    v = 38; v &= 6; assert( v == 6 );
    v = 38; v |= 9; assert( v == 47 );
    v = 38; v ^= 5; assert( v == 35 );
    v = 38; v <<= 1; assert( v == 76 );
    v = 38; v >>= 1; assert( v == 19 );

    v = "abc"; v ~= "def"; assert( v == "abcdef" );

    // Test comparison
    assert( Value(0) < Value(42) );
    assert( Value(42) > Value(0) );
    assert( Value(21) == Value(21) );
    assert( Value(0) != Value(42) );
    assert( Value("bar") == Value("bar") );
    assert( Value("foo") != Value("bar") );

    // Test variants as AA keys
    {
        auto v1 = Value(42);
        auto v2 = Value("foo");
        auto v3 = Value(3.5);

        int[Value] hash;
        hash[v1] = 0;
        hash[v2] = 1;
        hash[v3] = 2;

        assert( hash[v1] == 0 );
        assert( hash[v2] == 1 );
        assert( hash[v3] == 2 );
    }

    // Test AA storage
    {
        int[char[]] hash;
        hash["a"] = 1;
        hash["b"] = 2;
        hash["c"] = 3;
        Value vhash = hash;

        assert( vhash.get!(int[char[]])["a"] == 1 );
        assert( vhash.get!(int[char[]])["b"] == 2 );
        assert( vhash.get!(int[char[]])["c"] == 3 );
    }

    // toHash is type-sensitive and consistent with equality.
    assert( Value(42).toHash() == Value(42).toHash() );
    assert( Value(42).toHash() != Value(43).toHash() );
    assert( Value(42).toHash() != Value("42").toHash() );

    // Equal-but-distinct array instances hash equally (content-based hashing),
    // which is what makes Value usable as an associative-array key.
    {
        auto s1 = "hello".idup;
        auto s2 = "hello".idup;
        assert( s1.ptr !is s2.ptr );
        assert( Value(s1) == Value(s2) );
        assert( Value(s1).toHash() == Value(s2).toHash() );
    }
}

unittest
{
    import std.exception : assertThrown;

    static class K {}

    // Regression: this goes through opAssign!(const K) -> getRtti!(const K),
    // which used to fail to compile inside the class-RTTI registration.
    const K k = new K;
    Value v = k;
    assert(v.get!(const K) is k);

    // Something derived is read as const by way of its base just as well.
    static class Derived : K {}
    auto derived = new Derived;
    assert(Value(derived).get!(const K) is derived);
    assert(Value(derived).get!(const Object) is derived);

    // But it does not lose a const on the way.
    const Derived kept = derived;
    assert(Value(kept).get!(const K) is kept);
    assertThrown!ValueTypeMismatchException(Value(kept).get!K);
}

unittest
{
    // A Value is a copy, and a qualifier on something through which nothing is
    // reachable does not survive one -- the bytes belong to the Value now, and
    // nobody is left to be promised anything about them.
    immutable float pinned = 12.5f;
    auto v = Value(pinned);

    assert(v.typeinfo == getRtti!float);
    assert(v.get!float == 12.5f);

    // Which is what lets the property system store it: the same question it
    // asks before writing a value into a property of type float.
    assert(getRtti!float.isAssignableFrom(cast(immutable(Rtti)) v.typeinfo));

    static struct Plain { float x; float y; }
    immutable Plain frozen = Plain(1, 2);
    assert(Value(frozen).typeinfo == getRtti!Plain);

    const int counted = 7;
    assert(Value(counted).typeinfo == getRtti!int);

    // What reaches further keeps its qualifier: what was copied is the handle,
    // and the promise is about the other end of it.
    auto text = Value("cherry");
    assert(text.typeinfo == getRtti!(immutable(char)[]));
    assert(text.typeinfo != getRtti!(char[]), "string is not char[], and must not become it");

    immutable(int)[] frozenItems = [1, 2, 3];
    assert(Value(frozenItems).typeinfo == getRtti!(immutable(int)[]));
}

unittest
{
    // Equality, ordering and hashing answer the same way about floats, which
    // IEEE on its own does not give: it makes NaN unequal to itself, and the
    // bytes make -0.0 unequal to 0.0.
    auto nan1 = Value(double.nan);
    auto nan2 = Value(double.nan);
    auto zero = Value(0.0);
    auto negZero = Value(-0.0);
    auto one = Value(1.0);

    assert(nan1 == nan2, "a value must equal itself, or it can never be found again");
    assert(nan1.opCmp(nan2) == 0);
    assert(nan1.toHash() == nan2.toHash());

    assert(zero == negZero, "one number, whatever the bytes say");
    assert(zero.opCmp(negZero) == 0);
    assert(zero.toHash() == negZero.toHash(), "equal values, equal hashes");

    // NaN is ordered arbitrarily but totally, so a sorted container has
    // somewhere to put it -- and 0 no longer means "equal or unordered".
    assert(nan1.opCmp(one) < 0);
    assert(one.opCmp(nan1) > 0);

    // Ordinary ordering is untouched.
    assert(one.opCmp(Value(2.0)) < 0);
    assert(Value(2.0).opCmp(one) > 0);
    assert(one.opCmp(Value(1.0)) == 0);
    assert(one == Value(1.0));
    assert(one != Value(2.0));

    // A real is compared at its own width.  Both of these round to the same
    // double, and ordering read them as one -- so it called them equal while
    // equality, which went by the bytes, did not.
    assert(Value(1.0L + real.epsilon) != Value(1.0L));
    assert(Value(1.0L + real.epsilon).opCmp(Value(1.0L)) > 0);
    assert(Value(1.0L) == Value(1.0L));
    assert(Value(1.0L).opCmp(Value(1.0L)) == 0);
}

unittest
{
    // A number is one number whatever type holds it.
    assert(Value(1) == Value(1.0f));
    assert(Value(1.0f) == Value(1));
    assert(Value(1) == Value(1L) && Value(1L) == Value(1.0));
    assert(Value(cast(ubyte) 200) == Value(200));
    assert(Value(0.5f) == Value(0.5));
    assert(Value(1) != Value(1.5f));

    // 0.1 is not one of those: rounding it to float gives another number.
    assert(Value(0.1f) != Value(0.1));

    // Equal values hash alike, or a container would lose them.
    assert(Value(1).toHash() == Value(1.0f).toHash());
    assert(Value(1L).toHash() == Value(1.0).toHash());
    assert(Value(0).toHash() == Value(-0.0f).toHash());

    int[Value] seen;
    seen[Value(3)] = 1;
    seen[Value(3.0f)] += 1;
    assert(seen.length == 1 && seen[Value(3L)] == 2);

    // Signed against unsigned goes by magnitude, not by bits.
    assert(Value(-1) != Value(uint.max));
    assert(Value(-1L) != Value(ulong.max));
    assert(Value(-1) < Value(0u));
    assert(Value(ulong.max) > Value(long.max));

    // And an integer is compared to its last digit: long.max is one less than
    // the double nearest to it.
    assert(Value(long.max) != Value(cast(double) long.max));
    assert(Value(long.max) < Value(cast(double) long.max));
    assert(Value(long.max) != Value(long.max - 1));

    assert(Value(1) < Value(2.5f));
    assert(Value(2.5f) > Value(1));
    assert(Value(-3) < Value(-2) && Value(-2) < Value(-1.5));

    // The same against a bare number, either way round.
    assert(Value(1) == 1.0f && Value(1.0f) == 1);
    assert(Value(1.5f) != 1 && Value(1.5f) > 1 && Value(1) < 1.5);
    assert(Value(double.nan) != double.nan, "a bare NaN keeps to IEEE");
}

unittest
{
    // Reading converts, the way the assignment would in D.  It used to copy
    // the bytes, so an int 1 read as a float was 1.4e-45.
    assert(Value(1).get!float == 1.0f);
    assert(Value(1).get!double == 1.0);
    assert(Value(1.5f).get!double == 1.5);
    assert(Value(-1).get!long == -1L);
    assert(Value(uint.max).get!long == 4_294_967_295L);
    assert(Value('a').get!int == 97);
    assert(Value(true).get!int == 1);

    enum Corner { near = 3, far = 7 }
    assert(Value(Corner.far).get!int == 7);
    assert(Value(Corner.far).get!float == 7.0f);
    assert(Value(Corner.far).get!Corner == Corner.far);

    // What does not fit is still refused rather than cut to size.
    import std.exception : assertThrown;

    assertThrown!ValueTypeMismatchException(Value(300).get!ubyte);
    assertThrown!ValueTypeMismatchException(Value(1.5f).get!int);
    assertThrown!ValueTypeMismatchException(Value(Corner.far).get!byte);
    assertThrown!ValueTypeMismatchException(Value("1").get!int);
}

unittest
{
    // bool, a character and an enum are not numbers, though each is stored as
    // one: a property that shows what it is given shows `true`, 1 and 'a'
    // differently, and has to hear about the change.
    enum Fruit { apple, pear }
    enum Tool { hammer, saw }

    assert(Value(true) != Value(1));
    assert(Value('a') != Value(97));
    assert(Value(Fruit.pear) != Value(1));
    assert(Value(Fruit.pear) != Value(Tool.saw));

    assert(Value(true) == Value(true) && Value('a') == Value('a'));
    assert(Value(Fruit.pear) == Value(Fruit.pear));
    assert(Value(false) < Value(true) && Value('a') < Value('b'));
}

unittest
{
    // What does not fit into the storage is looked through for references, unless
    // its type has none.
    import core.memory : GC;

    static struct Large { Object object; size_t[3] rest; }
    static struct Numbers { size_t[4] numbers; }

    static bool isScanned(ref Value value)
    {
        return (GC.getAttr(GC.addrOf(value.ptr)) & GC.BlkAttr.NO_SCAN) == 0;
    }

    auto object = new Object;
    auto value = Value(Large(object));

    assert(value.get!Large.object is object);
    assert(isScanned(value));

    value = Numbers([1, 2, 3, 4]);
    assert(value.get!Numbers.numbers == [1, 2, 3, 4]);
    assert(!isScanned(value));
}

unittest
{
    // convertedTo is get for a type known only at run time.
    auto asFloat = Value(100).convertedTo(getRtti!float);
    assert(asFloat.typeinfo is getRtti!float);
    assert(asFloat.get!float == 100.0f);

    auto asLong = Value(-1).convertedTo(getRtti!long);
    assert(asLong.typeinfo is getRtti!long && asLong.get!long == -1);

    assert(Value(7).convertedTo(getRtti!real).get!real == 7.0L);
    assert(Value(cast(byte) -5).convertedTo(getRtti!short).get!short == -5);
    assert(Value(cast(ubyte) 2).convertedTo(getRtti!bool).get!bool);

    // Only numbers change, and only where they fit.
    assert(Value("text").convertedTo(getRtti!float).get!string == "text");
    assert(Value(1.5f).convertedTo(getRtti!int).typeinfo is getRtti!float);
    assert(Value(3).convertedTo(getRtti!string).typeinfo is getRtti!int);
    assert(Value.init.convertedTo(getRtti!float).empty);
}

unittest
{
    // In words.
    enum Side { near, far }
    enum Flags { a = 1, b = 2 }
    static struct Pair { int x, y; }
    static class Named { override string toString() const { return "a name"; } }

    assert(Value("text").toString() == "text" && Value("text"w).toString() == "text");
    assert(Value("text"d.dup).toString() == "text");
    assert(Value(42).toString() == "42" && Value(cast(byte) -3).toString() == "-3");
    assert(Value(ulong.max).toString() == "18446744073709551615");
    assert(Value(0.5f).toString() == "0.5" && Value(0.1).toString() == "0.1");
    assert(Value(true).toString() == "true" && Value('x').toString() == "x");
    assert(Value(Side.far).toString() == "far");
    assert(Value(cast(Flags) 3).toString() == "3");
    assert(Value(new Named).toString() == "a name");
    assert(Value.init.toString() == "" && Value(cast(Named) null).toString() == "");
    assert(Value(Pair(1, 2)).toString().length > 0);
}
