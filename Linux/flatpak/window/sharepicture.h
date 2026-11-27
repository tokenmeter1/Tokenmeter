// The Share sheet's picture (ui/ShareSheet.qml): saving it with the card's figures inside it, and copying it, which
// QML can't do on its own. The window hands it to the pages as `sharePicture`; without it (Qt's `qml` tool) the
// sheet saves with Canvas.save and has no Copy Image.
#pragma once

#include <QImage>
#include <QList>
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
    // Saves the card's page (ui/ShareCard.js page(): HTML with the picture and the card inside it) in
    // Pictures/Tokenmeter as `name`. Returns the path, or "" when it couldn't be saved.
    Q_INVOKABLE QString savePage(const QString &html, const QString &name) const;
    // Saves a text file (a standard run's signed .tmbench, ui/StandardRuns.qml) in Pictures/Tokenmeter beside the
    // cards, as `name`. Returns the path, or "" when it couldn't be saved.
    Q_INVOKABLE QString saveText(const QString &text, const QString &name) const;
    // Puts the picture on the clipboard. Returns whether it could be read.
    Q_INVOKABLE bool copy(const QString &dataUrl) const;

    // A moving card (the Machine Room, Gizmo) saved as a looping GIF, the same as ui/ShareLoop.js makes in the
    // browsers: the sheet paints each frame and hands it over with loopFrame, then saveLoop writes the GIF in
    // Pictures/Tokenmeter as `name`, `delay` hundredths of a second a frame, and forgets the frames. Returns the
    // path, or "" when it couldn't be saved.
    Q_INVOKABLE void loopFrame(const QString &dataUrl);
    Q_INVOKABLE QString saveLoop(const QString &name, int delay);
    Q_INVOKABLE void loopReset() { m_frames.clear(); }

    // A friend's card to compare (ui/LabPage.qml): the start of a Tokenmeter PNG or page, in base64, which is all
    // the service reads (its card sits there). pickCard asks for the file and returns "" when nothing was picked;
    // readCard reads a file dropped on the page, by its file:// URL or path.
    Q_INVOKABLE QString pickCard() const;
    Q_INVOKABLE QString readCard(const QString &url) const;
    static constexpr qint64 cardHead = 262144;

    // A looping GIF of the frames (all the same size); only what changes from frame to frame is written.
    static QByteArray gif(const QList<QImage> &frames, int delay);

    // The PNG's bytes with a tEXt chunk after its header; the bytes unchanged when they aren't a PNG.
    static QByteArray withText(const QByteArray &png, const QByteArray &keyword, const QByteArray &text);

private:
    QList<QImage> m_frames;
};
