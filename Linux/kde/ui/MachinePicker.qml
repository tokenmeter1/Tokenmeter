import QtQuick
import QtQuick.Controls

// Whose history Usage and Performance show: every machine's together, this computer's, or one of the other
// machines that share theirs. Hidden until a machine added in Settings shares its usage history.
ComboBox {
    id: picker
    property Backend backend
    readonly property var choices: [{ id: "all", name: "All Machines" }, { id: "here", name: "This Computer" }]
        .concat(backend.sharers.map(function (sharer) { return { id: sharer.address, name: sharer.name } }))

    visible: backend.sharers.length > 0
    model: choices
    textRole: "name"
    implicitWidth: 170
    currentIndex: Math.max(0, choices.findIndex(function (choice) { return choice.id === backend.machineScope }))
    onActivated: function (index) { backend.machine = choices[index].id }
    ToolTip.visible: hovered && !popup.visible
    ToolTip.delay: 600
    ToolTip.text: "All Machines adds up this computer and the machines that share their usage history. A server two machines both watch is counted once."
}
