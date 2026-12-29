/**
 * Provides $(D CollectionBase) - a dynamically sized, type-checked container of
 * $(D Value) instances - and $(D Collection!T), a statically typed facade over it.
 *
 * Every item stored in a collection must be assignable to the item type given
 * at construction time; an attempt to store anything else throws
 * $(D ValueTypeException). All mutating operations raise the single
 * $(D onChanged) event; its first argument ($(D OperationKind)) tells what
 * happened and the second ($(D ChangedEventArgs)) describes where.
 *
 * Notification rules:
 * $(UL
 *   $(LI $(D beforeRemove) is raised $(I before) the items are dropped, so the
 *        handler can still read them through $(D item). If the handler throws,
 *        the removal is cancelled and the collection stays unchanged.)
 *   $(LI $(D removed) follows it once the items are gone. Work that depends on
 *        the new content, such as a layout pass, belongs here and not in
 *        $(D beforeRemove), which still sees the old one.)
 *   $(LI All other notifications are raised $(I after) the change has been made.
 *        If a handler throws, the exception propagates to the caller, but the
 *        change is not rolled back.)
 *   $(LI A handler must not modify the collection it is being notified by.
 *        This is checked with an assertion in debug builds.)
 * )
 */
module cherry.core.containers.collection;

import std.algorithm.iteration : map;

import cherry.core.value;
import cherry.core.rtti;
import cherry.core.multicast;

/// The kind of change reported by $(D CollectionBase.onChanged).
enum OperationKind
{
    /// Items were replaced in place. $(D oldValue) is filled for a single item.
    set,

    /// An item was added to the end. $(D index) is its position.
    append,

    /// An item was inserted. $(D index) is its position.
    insert,

    /// An item was moved from $(D index) to $(D newIndex).
    move,

    /// $(D count) items starting at $(D index) are about to be removed.
    /// The collection is still intact at the time of the call.
    beforeRemove,

    /// $(D count) items that started at $(D index) have been removed. They are
    /// no longer in the collection and are passed in $(D removedItems).
    removed
}

/**
 * Describes a change. Which fields are meaningful depends on the
 * $(D OperationKind):
 *
 * $(TABLE
 *   $(TR $(TH kind) $(TH index) $(TH newIndex) $(TH count) $(TH oldValue))
 *   $(TR $(TD set)          $(TD first changed) $(TD = index) $(TD items changed) $(TD replaced item if count == 1))
 *   $(TR $(TD append)       $(TD new item)      $(TD = index) $(TD 1) $(TD -))
 *   $(TR $(TD insert)       $(TD new item)      $(TD = index) $(TD 1) $(TD -))
 *   $(TR $(TD move)         $(TD old position)  $(TD new position) $(TD 1) $(TD -))
 *   $(TR $(TD beforeRemove) $(TD first removed) $(TD = index) $(TD items removed) $(TD -))
 *   $(TR $(TD removed)      $(TD first removed) $(TD = index) $(TD items removed) $(TD -))
 * )
 *
 * $(D removedItems) is filled for $(D removed) only and holds the $(D count)
 * items in the order they had in the collection.
 */
struct ChangedEventArgs
{
    size_t index;
    size_t newIndex;
    size_t count;
    Value oldValue;
    Value[] removedItems;
}

alias CollectionChangedEvent = void delegate(OperationKind, ChangedEventArgs);

/// Thrown when a value of an unsuitable type is stored in a collection.
class ValueTypeException : Exception
{
    this(string msg, string file = __FILE__, size_t line = __LINE__) pure nothrow @safe
    {
        super(msg, file, line);
    }
}

private enum reentrancyMessage = "The collection must not be modified from within a change notification";

/**
 * A collection of values of a specific type.
 *
 * The collection owns a plain array of $(D Value) and keeps its items in
 * insertion order. Indices are always in the range $(D [0 .. length)) and are
 * invalidated by any operation that adds, removes or moves items.
 */
class CollectionBase
{
    /// A collection cannot be created without an item type.
    @disable this();

    /**
     * Creates a new collection of values of the specified type.
     *
     * Params:
     *   itemRtti = Runtime type information of the items this collection is
     *              allowed to store. Values of any type assignable to it (e.g.
     *              subclasses) are accepted as well.
     */
    this(immutable(Rtti) itemRtti)
    {
        _itemRtti = itemRtti;
    }

    /**
     * Returns the Rtti of the items stored in this collection.
     *
     * Returns:
     *   The item type passed to the constructor. It never changes during the
     *   lifetime of the collection.
     */
    @property immutable(Rtti) itemRtti() pure const nothrow @nogc
    {
        return _itemRtti;
    }

    /**
     * Returns the number of items in this collection.
     *
     * Returns:
     *   The item count, or 0 for an empty collection.
     */
    @property size_t length() pure const nothrow @nogc
    {
        return _container.length;
    }

    /**
     * Returns the first item in this collection.
     *
     * Returns:
     *   The item at index 0, or $(D Value.init) if the collection is empty.
     */
    @property Value front() const
    {
        if (_container.length > 0)
            return Value(_container[0]);
        else
            return Value.init;
    }

    /**
     * Returns the last item in this collection.
     *
     * Returns:
     *   The item at index $(D length - 1), or $(D Value.init) if the collection
     *   is empty.
     */
    @property Value back() const 
    {
        if (_container.length > 0)
            return Value(_container[_container.length - 1]);
        else
            return Value.init;
    }

    /**
     * The event raised by every mutating operation.
     *
     * Handlers have the signature $(D void(OperationKind, ChangedEventArgs));
     * see $(D OperationKind) and $(D ChangedEventArgs) for the meaning of the
     * arguments, and the module description for the notification rules.
     */
    @event auto onChanged() 
    {
        return eventAccessor(&_onChanged);
    }

    /**
     * Returns true if this collection is empty, false otherwise.
     *
     * Returns:
     *   $(D true) when $(D length == 0).
     */
    @property bool empty() pure const nothrow @nogc
    {
        return (_container.length == 0);
    }

    /**
     * Returns the item at the specified index.
     *
     * Params:
     *   index = The index of the item to retrieve. Must be less than $(D length).
     *
     * Returns:
     *   The item at the specified index.
     */
    Value item(size_t index) const
    in {
        assert(index < _container.length, "Item index is out of range");
    }     
    do {
        return Value(_container[index]);
    }

    /**
     * Sets the item at the specified index.
     *
     * The new value is type-checked against $(D itemRtti) before it replaces
     * the old one. On success $(D onChanged) is raised with
     * $(D OperationKind.set); the replaced item is passed in
     * $(D ChangedEventArgs.oldValue).
     *
     * Params:
     *   index = The index of the item to set. Must be less than $(D length).
     *   value = The new value to set.
     *
     * Returns:
     *   The value that was set.
     *
     * Throws:
     *   $(D ValueTypeException) if $(D value) is not assignable to
     *   $(D itemRtti); in that case the collection is left unchanged.
     */
    Value set(size_t index, Value value)
    in {
        assert(index < _container.length, "Item index is out of range");
        assert(!_notifying, reentrancyMessage);
    }
    do {
        validateValue(value);

        Value oldValue = _container[index];
        _container[index] = value;
        notify(OperationKind.set, index, index, 1, oldValue);
        return value;
    }

    /**
     * Appends an item to the end of this collection.
     *
     * The item is type-checked against $(D itemRtti) before it is stored. On
     * success $(D onChanged) is raised with $(D OperationKind.append).
     *
     * Params:
     *   item = The value to append.
     *
     * Returns:
     *   The index of the appended item, i.e. the length the collection had
     *   before the call.
     *
     * Throws:
     *   $(D ValueTypeException) if $(D item) is not assignable to
     *   $(D itemRtti); in that case the collection is left unchanged.
     */
    size_t add(Value item)
    in {
        assert(!_notifying, reentrancyMessage);
    }
    do {
        validateValue(item);

        size_t index = _container.length;

        _container ~= item;
        notify(OperationKind.append, index, index, 1);

        return index; 
    }

    /**
     * Inserts an item at the specified position, shifting all following items
     * one position to the right.
     *
     * Params:
     *   item  = The value to insert.
     *   index = The position the item should occupy afterwards. Must not be
     *           greater than $(D length); passing $(D length) behaves like
     *           $(D add) except that $(D OperationKind.insert) is raised.
     *
     * Returns:
     *   The index at which the item was inserted (the same value as $(D index)).
     *
     * Throws:
     *   $(D ValueTypeException) if $(D item) is not assignable to
     *   $(D itemRtti); in that case the collection is left unchanged.
     */
    size_t insert(Value item, size_t index)
    in {
        assert(index <= _container.length, "Insert index is out of range");
        assert(!_notifying, reentrancyMessage);
    }
    do {
        validateValue(item);

        _container ~= Value.init;

        foreach_reverse (i; index .. _container.length - 1)
            _container[i + 1] = _container[i];

        _container[index] = item;
        notify(OperationKind.insert, index, index, 1);

        return index;
    }

    /**
     * Moves an item to another position within this collection.
     *
     * The items between the old and the new position are shifted by one
     * position so that no gap appears and no item is lost. Afterwards
     * $(D onChanged) is raised with $(D OperationKind.move); nothing is raised
     * if the positions are equal.
     *
     * Params:
     *   oldIndex = The current index of the item to move.
     *   newIndex = The index the item should have afterwards.
     *
     * Returns:
     *   The new index of the moved item (the same value as $(D newIndex)).
     */
    size_t move(size_t oldIndex, size_t newIndex)
    in {
        assert(oldIndex < _container.length, "Old index is out of range");
        assert(newIndex < _container.length, "New index is out of range");
        assert(!_notifying, reentrancyMessage);
    }
    do {
        if (oldIndex == newIndex)
            return newIndex;

        Value curItem = _container[oldIndex];

        if (newIndex > oldIndex)
        {
            // shift (oldIndex .. newIndex] one position to the left
            foreach (i; oldIndex .. newIndex)
                _container[i] = _container[i + 1];
        }
        else
        {
            // shift [newIndex .. oldIndex) one position to the right
            foreach_reverse (i; newIndex .. oldIndex)
                _container[i + 1] = _container[i];
        }

        _container[newIndex] = curItem;
        notify(OperationKind.move, oldIndex, newIndex, 1);

        return newIndex;
    }

    /**
     * Removes the item at the specified index, shifting all following items one
     * position to the left.
     *
     * Before the item is dropped $(D onChanged) is raised with
     * $(D OperationKind.beforeRemove); at that point the collection is still
     * intact, so the item being removed is available via $(D item(index)).
     * If a handler throws, the item is not removed. Once it is gone,
     * $(D OperationKind.removed) is raised.
     *
     * Params:
     *   index = The index of the item to remove. Must be less than $(D length).
     */
    void remove(size_t index)
    in {
        assert(index < _container.length, "Item index is out of range");
        assert(!_notifying, reentrancyMessage);
    }
    do {
        notify(OperationKind.beforeRemove, index, index, 1);

        Value[] items = [_container[index]];

        for (size_t i = index; i < _container.length - 1; i++)
            _container[i] = _container[i + 1];

        shrinkTo(_container.length - 1);
        notify(OperationKind.removed, index, index, 1, Value.init, items);
    }

    /**
     * Removes the last item of this collection.
     *
     * Does nothing if the collection is already empty. Otherwise behaves
     * exactly like $(D remove(length - 1)) and therefore raises
     * $(D OperationKind.beforeRemove) and $(D OperationKind.removed).
     */
    void removeBack()
    {
        if (_container.length > 0)
            remove(_container.length - 1);
    }

    /**
     * Removes all items from this collection at once.
     *
     * $(D OperationKind.beforeRemove) is raised $(B once), while the collection
     * is still fully populated: $(D index) is 0 and $(D count) is the number
     * of items about to be removed. If a handler throws, nothing is removed.
     * $(D OperationKind.removed) follows, also once, when the collection is
     * empty. Nothing is raised for an already empty collection.
     */
    void clear()
    in {
        assert(!_notifying, reentrancyMessage);
    }
    do {
        if (!empty) 
        {
            notify(OperationKind.beforeRemove, 0, 0, _container.length);

            Value[] items = _container.dup;

            shrinkTo(0);
            notify(OperationKind.removed, 0, 0, items.length, Value.init, items);
        }
    }

    /**
     * Replaces the whole content of this collection with the given items.
     *
     * All items are validated first (see $(D validateItems)), so an unsuitable
     * value leaves the collection untouched. Then the old content is dropped exactly like in
     * $(D clear) (one $(D OperationKind.beforeRemove) and one
     * $(D OperationKind.removed), nothing for an empty collection) and the new items are added one by one, each raising
     * $(D OperationKind.append). If a handler throws in the middle, the
     * collection keeps the items added so far.
     *
     * Params:
     *   items = The new content. It may be a view of this very collection's
     *           items: the values are copied before anything is removed.
     *
     * Throws:
     *   $(D ValueTypeException) if any item is not assignable to $(D itemRtti).
     */
    void assign(Value[] items)
    in {
        assert(!_notifying, reentrancyMessage);
    }
    do {
        validateItems(items);

        // copy first, in case 'items' aliases the internal storage
        Value[] copy = items.dup;

        clear();
        foreach (v; copy)
            add(v);
    }

protected:
    /**
     * Validates a whole batch that is about to replace the content of the
     * collection (see $(D assign)). It is called $(I before) anything is
     * removed. The default implementation checks every item with
     * $(D validateValue). A derived class can override it when the batch needs
     * different rules than a single item, e.g. when items that are in the
     * collection right now may be added again, or when duplicates inside the
     * batch must be detected before the collection is touched.
     *
     * Note that after the old content is cleared every item is still added
     * through $(D add), i.e. checked by $(D validateValue) once more.
     */
    void validateItems(Value[] items)
    {
        foreach (ref v; items)
            validateValue(v);
    }

    void validateValue(Value v)
    {
        if (!_itemRtti.isAssignableFrom(v.typeinfo))
            throw new ValueTypeException("This collection cannot store an element of " ~ v.typeinfo.toString() ~ " type");
    }

    /**
     * Raises $(D onChanged).
     *
     * Params:
     *   kind         = What happened.
     *   index        = See $(D ChangedEventArgs.index).
     *   newIndex     = See $(D ChangedEventArgs.newIndex).
     *   count        = See $(D ChangedEventArgs.count).
     *   oldValue     = See $(D ChangedEventArgs.oldValue).
     *   removedItems = See $(D ChangedEventArgs.removedItems).
     */
    void notify(OperationKind kind, size_t index, size_t newIndex, size_t count,
                Value oldValue = Value.init, Value[] removedItems = null)
    {
        _notifying = true;
        scope(exit) _notifying = false;

        _onChanged(kind, ChangedEventArgs(index, newIndex, count, oldValue, removedItems));
    }

    Value[] _container;
    immutable(Rtti) _itemRtti;
    Multicast!CollectionChangedEvent _onChanged;

private:
    /// Shrinks the storage, clearing the dropped slots so that the GC does not
    /// keep removed items alive, and keeps the spare capacity reusable.
    void shrinkTo(size_t newLength)
    {
        _container[newLength .. $] = Value.init;
        _container.length = newLength;
        _container.assumeSafeAppend();
    }

    bool _notifying;
}

/// Basic operations on a collection of ints.
unittest
{
    import std.exception : assertThrown;

    CollectionBase c = new CollectionBase(getRtti!int);
    
    // new collection is empty
    assert(c.empty);
    assert(c.front.empty);
    assert(c.back.empty);
    assert(c.length == 0);
    
    // add items to the collection
    c.add(Value(1));
    c.add(Value(2));
    c.add(Value(5));
    assert(c.length == 3);
    assert(!c.empty);
    assert(c.item(0) == 1);
    assert(c.item(1) == 2);
    assert(c.item(2) == 5);

    // Add wrong value
    assertThrown!ValueTypeException(
        c.add(Value("text"))
    );
    assert(c.length == 3);
    
    // insert items to the collection
    assert(c.insert(Value(3), 2) == 2);
    assert(c.insert(Value(4), 3) == 3);
    assert(c.insert(Value(6), 5) == 5);
    assert(c.insert(Value(0), 0) == 0);
    assert(c.length == 7);
    assert(!c.empty);
    assert(c.item(0) == 0);
    assert(c.item(1) == 1);
    assert(c.item(2) == 2);
    assert(c.item(3) == 3);
    assert(c.item(4) == 4);
    assert(c.item(5) == 5);
    assert(c.item(6) == 6);

    // Insert wrong value
    assertThrown!ValueTypeException(
        c.insert(Value("text"), 3)
    );
    assert(c.length == 7);

    // move item to right
    assert(c.move(0, 4) == 4);
    assert(c.item(0) == 1);
    assert(c.item(1) == 2);
    assert(c.item(2) == 3);
    assert(c.item(3) == 4);
    assert(c.item(4) == 0);
    assert(c.item(5) == 5);
    assert(c.item(6) == 6);

    // move item to left
    assert(c.move(4, 0) == 0);
    assert(c.item(0) == 0);
    assert(c.item(1) == 1);
    assert(c.item(2) == 2);
    assert(c.item(3) == 3);
    assert(c.item(4) == 4);
    assert(c.item(5) == 5);
    assert(c.item(6) == 6);

    // remove first item
    c.remove(0);
    assert(c.length == 6);
    assert(c.item(0) == 1);
    assert(c.item(1) == 2);
    assert(c.item(2) == 3);
    assert(c.item(3) == 4);
    assert(c.item(4) == 5);
    assert(c.item(5) == 6);

    // remove last item
    c.removeBack;
    assert(c.length == 5);
    assert(c.item(0) == 1);
    assert(c.item(1) == 2);
    assert(c.item(2) == 3);
    assert(c.item(3) == 4);
    assert(c.item(4) == 5);

    // remove middle item
    c.remove(2);
    assert(c.length == 4);
    assert(c.item(0) == 1);
    assert(c.item(1) == 2);
    assert(c.item(2) == 4);
    assert(c.item(3) == 5);

    // set item
    assert(c.set(0, Value(10)).get!int == 10);
    assert(c.item(0) == 10);
    assert(c.item(1) == 2);
    assert(c.item(2) == 4);
    assert(c.item(3) == 5);

    // Set wrong value
    assertThrown!ValueTypeException(
        c.set(2, Value("text"))
    );
    assert(c.item(2) == 4);

    // the storage stays usable after shrinking
    c.remove(3);
    c.add(Value(7));
    assert(c.length == 4);
    assert(c.item(3) == 7);

    // clear collection
    c.clear();
    assert(c.empty);
    assert(c.front.empty);
    assert(c.back.empty);
    assert(c.length == 0);

    // ... and after clearing
    c.add(Value(1));
    assert(c.length == 1);
    assert(c.item(0) == 1);
}

/// $(D beforeRemove) sees the collection intact; $(D set) reports the old value.
unittest
{
    auto c = new CollectionBase(getRtti!int);
    foreach (i; 0 .. 4)
        c.add(Value(i));

    Value seen;
    Value replaced;
    size_t seenLength;
    size_t calls;
    size_t removed;

    void handler(OperationKind kind, ChangedEventArgs args)
    {
        if (kind == OperationKind.beforeRemove)
        {
            calls++;
            removed += args.count;
            seen = c.item(args.index);
            seenLength = c.length;
        }
        else if (kind == OperationKind.set)
        {
            replaced = args.oldValue;
        }
    }

    c.onChanged ~= &handler;

    // remove: the item is still there while the handler runs
    c.remove(1);
    assert(calls == 1);
    assert(removed == 1);
    assert(seen == 1);
    assert(seenLength == 4);
    assert(c.length == 3);

    // clear: a single notification covering all items
    c.clear();
    assert(calls == 2);
    assert(removed == 4);
    assert(seenLength == 3);
    assert(c.empty);

    // clear of an empty collection raises nothing
    c.clear();
    assert(calls == 2);

    // set: the replaced value is reported
    c.add(Value(5));
    c.set(0, Value(6));
    assert(replaced == 5);
}

/// $(D removed) comes after the change and carries the items that are gone.
unittest
{
    import std.exception : assertThrown;

    auto c = new CollectionBase(getRtti!int);
    foreach (i; 0 .. 4)
        c.add(Value(i));

    OperationKind[] kinds;
    ChangedEventArgs last;
    size_t seenLength;
    bool veto;

    void handler(OperationKind kind, ChangedEventArgs args)
    {
        kinds ~= kind;
        last = args;
        seenLength = c.length;

        if (veto && kind == OperationKind.beforeRemove)
            throw new Exception("no");
    }

    c.onChanged ~= &handler;

    c.remove(1);
    assert(kinds == [OperationKind.beforeRemove, OperationKind.removed]);
    assert(seenLength == 3);
    assert(last.index == 1);
    assert(last.count == 1);
    assert(last.removedItems.length == 1);
    assert(last.removedItems[0] == 1);
    assert(c.item(1) == 2);

    // a cancelled removal never gets as far as removed
    kinds = null;
    veto = true;
    assertThrown(c.remove(0));
    assertThrown(c.clear());
    assert(kinds == [OperationKind.beforeRemove, OperationKind.beforeRemove]);
    assert(c.length == 3);
    veto = false;

    // clear: one notification with every item, in order
    kinds = null;
    c.clear();
    assert(kinds == [OperationKind.beforeRemove, OperationKind.removed]);
    assert(seenLength == 0);
    assert(last.index == 0);
    assert(last.count == 3);
    assert(last.removedItems.length == 3);
    assert(last.removedItems[0] == 0);
    assert(last.removedItems[1] == 2);
    assert(last.removedItems[2] == 3);

    // the items handed out do not share storage with the collection
    c.add(Value(9));
    assert(last.removedItems.length == 0);
    c.clear();
    auto kept = last.removedItems;
    c.add(Value(10));
    assert(kept[0] == 9);
}


/**
 * A statically typed facade over $(D CollectionBase).
 *
 * Besides the $(D Value)-based interface of the base class it offers
 * $(D T)-based overloads and the index, slice and dollar operators.
 * Everything that changes an item goes through $(D CollectionBase.set), so
 * type checks and notifications are the same for all access paths.
 *
 * The ranges returned by $(D opIndex()) and $(D opIndex(size_t[2])) are
 * read-only lazy views of the collection and are invalidated by any change.
 *
 * The content can be replaced with an array: $(D c = [1, 2, 3];). This works
 * only on an existing object (a $(D null) reference would be dereferenced), and
 * it is an assignment, not an initialization. $(D Collection!int c = [1, 2, 3];)
 * does not compile because D has no implicit conversion from an array to a
 * class; create the collection with $(D new Collection!int([1, 2, 3])) instead.
 *
 * $(B Note:) the postfix forms $(D c[i]++) and $(D c[i]--) are $(B not
 * supported). The compiler does not route them to $(D opIndexUnary) and
 * rejects them with "cannot modify expression ... because it is not an
 * lvalue". Use the prefix forms $(D ++c[i]) and $(D --c[i]), or
 * $(D c[i] += 1) and $(D c[i] -= 1) instead.
 */
class Collection(T) : CollectionBase
{
    this()
    {
        super(getRtti!T());
    }

    /// Creates a collection filled with the given items, without any
    /// notifications being observable (nobody can be subscribed yet).
    this(T[] items)
    {
        this();
        super.assign(toValues(items));
    }

    /**
     * Replaces the content of an $(I existing) collection with the given items,
     * so that $(D c = [1, 2, 3];) works. See $(D CollectionBase.assign) for the
     * notifications that are raised.
     */
    void opAssign(T[] items)
    {
        super.assign(toValues(items));
    }

    static if (!is(T == Value))
    {
        // Without these aliases the T-based overloads below would hide the
        // Value-based ones of the base class.
        alias set    = CollectionBase.set;
        alias add    = CollectionBase.add;
        alias insert = CollectionBase.insert;

        T set(size_t index, T value)     
        { 
            return super.set(index, Value(value)).get!T; 
        }

        size_t add(T value)                  
        { 
            return super.add(Value(value)); 
        }

        size_t insert(T value, size_t index) 
        { 
            return super.insert(Value(value), index); 
        }
    }

    T opIndex(size_t i) const 
    { 
        return _container[i].get!T(); 
    }

    T opIndexAssign(T v, size_t i)      
    { 
        super.set(i, Value(v));
        return v; 
    }

    /// $(D c[i] op= v): computed on a copy and stored through $(D set).
    T opIndexOpAssign(string op)(T v, size_t i)
    { 
        T cur = _container[i].get!T();
        mixin("cur " ~ op ~ "= v;");
        super.set(i, Value(cur));
        return cur; 
    }

    /// $(D ++c[i]) and $(D --c[i]) change the item and raise a notification.
    /// The postfix forms $(D c[i]++) and $(D c[i]--) are not supported, see the
    /// description of the class.
    T opIndexUnary(string op)(size_t i) if (op == "++" || op == "--")
    { 
        T cur = _container[i].get!T();
        mixin(op ~ "cur;");
        super.set(i, Value(cur));
        return cur;  
    }

    /// $(D +c[i]), $(D -c[i]) and $(D ~c[i]) only compute a result:
    /// the collection is not modified and nothing is raised.
    T opIndexUnary(string op)(size_t i) const if (op == "+" || op == "-" || op == "~")
    {
        T cur = _container[i].get!T();
        return mixin(op ~ "cur");
    }

    size_t opDollar(size_t dim : 0)() const 
    { 
        return length; 
    }

    size_t[2] opSlice(size_t dim : 0)(size_t i, size_t j) const 
    { 
        return [i, j]; 
    }

    /// A read-only view of all items as $(D T).
    auto opIndex() const
    { 
        return _container.map!(v => v.get!T()); 
    }

    /// A read-only view of the items in $(D [s[0] .. s[1])) as $(D T).
    auto opIndex(size_t[2] s) const
    in {
        assert(s[0] <= s[1] && s[1] <= _container.length, "Slice is out of range");
    }
    do { 
        return _container[s[0] .. s[1]].map!(v => v.get!T()); 
    }

    /// Assigns $(D v) to all items in $(D [s[0] .. s[1])). Raises a single
    /// $(D OperationKind.set) notification covering the whole range.
    void opIndexAssign(T v, size_t[2] s)
    in {
        assert(s[0] <= s[1] && s[1] <= _container.length, "Slice is out of range");
        assert(!_notifying, reentrancyMessage);
    }
    do { 
        Value value = Value(v);
        validateValue(value);

        if (s[0] == s[1])
            return;

        _container[s[0] .. s[1]] = value;
        notify(OperationKind.set, s[0], s[0], s[1] - s[0]); 
    }

private:
    static Value[] toValues(T[] items)
    {
        Value[] values = new Value[items.length];
        foreach (i, item; items)
            values[i] = Value(item);
        return values;
    }
}

/// Subclassing CollectionBase: a typed facade plus change notifications.
unittest
{
    class Test
    {
        this(int d) { data = d; }
        int data;
    }

    long index = -1;
    long oldIndex = -1;
    uint addedItemsCount = 0;
    uint removedItemsCount = 0;
    uint movedItemsCount = 0;
    uint changedItemsCount = 0;

    auto c = new Collection!Test;

    void testCollectionChanged(OperationKind kind, ChangedEventArgs args) 
    {
        final switch (kind) 
        {
            case OperationKind.set:
                index = args.index;
                changedItemsCount++;
                break;

            case OperationKind.append:
            case OperationKind.insert:
                index = args.index;
                addedItemsCount += args.count;
                break;

            case OperationKind.move:
                oldIndex = args.index;
                index = args.newIndex;
                movedItemsCount++;
                break;

            case OperationKind.beforeRemove:
                index = args.index;
                removedItemsCount += args.count;
                break;

            case OperationKind.removed:
                break;
        }
    }

    c.onChanged ~= &testCollectionChanged;

    /// collection is empty
    assert(c.empty);
    assert(c.length == 0);

    /// collection changes callback test
    c.add(new Test(10));
    assert(c.length == 1);
    assert(addedItemsCount == 1);
    assert(index == 0);
    c.add(new Test(20));
    c.add(new Test(30));
    c.add(new Test(40));
    assert(c.length == 4);
    assert(index == 3);
    c.remove(0);
    assert(c.length == 3);
    assert(index == 0);
    c.move(0, 2);
    assert(c.length == 3);
    assert(oldIndex == 0);
    assert(index == 2);
    c.removeBack();
    assert(c.length == 2);
    assert(index == 2);
    assert(addedItemsCount == 4);
    assert(movedItemsCount == 1);
    assert(removedItemsCount == 2);
    
    /// collection item set callback test
    assert(changedItemsCount == 0);
    // getting the element should not raise callback
    Test t = c[0];
    assert(t.data == 30);
    assert(changedItemsCount == 0);
    // assigning an element by index should raise callback
    c[0] = t;
    assert(changedItemsCount == 1);
    assert(index == 0);
    c[1] = new Test(100);
    assert(changedItemsCount == 2);
    assert(index == 1);
    assert(c[1].data == 100);

    /// clear collection callback test
    c.clear();
    assert(c.empty);
    assert(c.length == 0);
    assert(removedItemsCount == addedItemsCount);
}

/// Typed facade: operators, slices and access to the Value-based overloads.
unittest
{
    import std.algorithm.comparison : equal;

    auto c = new Collection!int;
    uint changes = 0;

    void counter(OperationKind kind, ChangedEventArgs args)
    {
        if (kind == OperationKind.set)
            changes++;
    }

    c.onChanged ~= &counter;

    c.add(1);               // add(T)
    c.add(Value(2));        // the base overload must stay reachable
    c.insert(3, 2);         // insert(T, size_t)
    assert(c.length == 3);
    assert(c[].equal([1, 2, 3]));

    // mutating operators raise exactly one notification each
    // (prefix form: postfix c[i]++ is not routed to opIndexUnary by the compiler)
    ++c[0];
    assert(c[0] == 2);
    assert(changes == 1);

    c[1] += 5;
    assert(c[1] == 7);
    assert(changes == 2);

    // non-mutating unary operators neither change anything nor notify
    assert(-c[0] == -2);
    assert(c[0] == 2);
    assert(changes == 2);

    // slices
    assert(c[0 .. 2].equal([2, 7]));
    assert(c[1 .. $].equal([7, 3]));

    c[0 .. 2] = 9;
    assert(c[].equal([9, 9, 3]));
    assert(changes == 3);

    // an empty slice changes nothing and notifies nobody
    c[1 .. 1] = 0;
    assert(c[].equal([9, 9, 3]));
    assert(changes == 3);
}

/// Replacing the content: CollectionBase.assign keeps the collection intact on type errors.
unittest
{
    import std.exception : assertThrown;

    auto c = new CollectionBase(getRtti!int);

    c.assign([Value(1), Value(2)]);
    assert(c.length == 2);
    assert(c.item(0) == 1);
    assert(c.item(1) == 2);

    // a wrong value anywhere in the array: nothing changes
    assertThrown!ValueTypeException(c.assign([Value(3), Value("text")]));
    assert(c.length == 2);
    assert(c.item(0) == 1);
    assert(c.item(1) == 2);
}

/// Array construction and assignment: c = [1, 2, 3]
unittest
{
    import std.algorithm.comparison : equal;
    import std.array : array;

    auto c = new Collection!int([1, 2, 3]);
    assert(c.length == 3);
    assert(c[].equal([1, 2, 3]));

    OperationKind[] kinds;
    size_t removed;

    void handler(OperationKind kind, ChangedEventArgs args)
    {
        kinds ~= kind;
        if (kind == OperationKind.beforeRemove)
            removed += args.count;
    }

    c.onChanged ~= &handler;

    // the old content goes away in one notification, the new one is appended item by item
    c = [4, 5];
    assert(c[].equal([4, 5]));
    assert(removed == 3);
    assert(kinds == [OperationKind.beforeRemove, OperationKind.removed,
                     OperationKind.append, OperationKind.append]);

    // assigning an empty array clears the collection
    int[] none;
    kinds.length = 0;
    c = none;
    assert(c.empty);
    assert(removed == 5);
    assert(kinds == [OperationKind.beforeRemove, OperationKind.removed]);

    // an empty collection has nothing to remove
    kinds.length = 0;
    c = [7];
    assert(c[].equal([7]));
    assert(kinds == [OperationKind.append]);

    // the source may be a view of the collection itself
    c = [1, 2, 3];
    c = c[].map!(v => v * 2).array;
    assert(c[].equal([2, 4, 6]));
}
