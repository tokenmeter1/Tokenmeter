import QtQml

// A list of keys that is only replaced when the keys themselves change. A Repeater given a JavaScript array
// makes every delegate again whenever the array is assigned, even an equal one, so a card's bars started
// from zero on each refresh. Repeaters over this list keep their delegates, and each looks its data up by key.
QtObject {
    // The keys as they are now; may be a new array on every refresh.
    property var values: []
    readonly property var keys: held
    property var held: []
    onValuesChanged: {
        var next = (values || []).map(String)
        if (next.length !== held.length || next.some(function (key, i) { return key !== held[i] })) held = next
    }
    Component.onCompleted: valuesChanged()
}
