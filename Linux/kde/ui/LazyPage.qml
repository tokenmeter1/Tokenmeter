import QtQuick
import QtQuick.Layouts

// A page of the main window that is built the first time it is opened, and kept from then on. Building all
// thirteen pages at launch took about 360 MB and most of the start-up time; the page the app opens on takes
// about 200 MB. `current` says whether this is the page showing, for the page's own `active`.
Loader {
    readonly property bool current: StackLayout.isCurrentItem
    active: false
    onCurrentChanged: if (current) active = true
    Component.onCompleted: if (current) active = true
}
