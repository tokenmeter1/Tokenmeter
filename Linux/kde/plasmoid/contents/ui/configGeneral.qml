import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_serviceUrl: address.text
    property alias cfg_showSpeed: speed.checked

    Kirigami.FormLayout {
        QQC2.TextField {
            id: address
            Kirigami.FormData.label: "Service address:"
            placeholderText: "http://127.0.0.1:7733"
        }
        QQC2.CheckBox {
            id: speed
            Kirigami.FormData.label: "In a panel:"
            text: "Show tokens per second next to the icon"
        }
    }
}
