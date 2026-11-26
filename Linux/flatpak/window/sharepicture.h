// The Share sheet's picture (ui/ShareSheet.qml): saving it with the card's figures inside it, and copying it, which
// QML can't do on its own. The window hands it to the pages as `sharePicture`; without it (Qt's `qml` tool) the
// sheet saves with Canvas.save and has no Copy Image.
#pragma once

#include <QObject>
#include <QString>

class SharePicture : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;

    // Saves a "data:image/png;base64,…" picture in Pictures/Tokenmeter as `name` (a number is added when the name
    // is taken), with `card` (the card's JSON, the same fields the picture shows) as a "tokenmeter-share" text
    // chunk. Returns the path, or "" when it couldn't be saved.
    Q_INVOKABLE QString save(const QString &dataUrl, const QString &card, const QString &name) const;
    // Puts the picture on the clipboard. Returns whether it could be read.
    Q_INVOKABLE bool copy(const QString &dataUrl) const;

    // The PNG's bytes with a tEXt chunk after its header; the bytes unchanged when they aren't a PNG.
    static QByteArray withText(const QByteArray &png, const QByteArray &keyword, const QByteArray &text);
};
