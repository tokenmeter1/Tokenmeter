package io.github.tokenmeter1.viewer;

import android.app.Activity;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Intent;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.ParcelFileDescriptor;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.util.Base64;
import android.webkit.JavascriptInterface;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.util.regex.Pattern;

/**
 * The web dashboard's Share sheet in the app (web/app.js, docs/wiki/Sharing.md): a WebView has no share sheet of
 * its own and doesn't save downloads, so the page hands its picture here as `TokenmeterApp`. Share hands it to
 * Android's share sheet through this provider, which serves only the pictures the page made, read only; Save keeps
 * it in Pictures/Tokenmeter. The picture is already checked for names and addresses by the service.
 */
public final class SharedPictures extends ContentProvider {
    static final String AUTHORITY = "io.github.tokenmeter1.viewer.pictures";
    // "tokenmeter-room-26-nov-2026.png" and the like (.gif and .mp4 for a moving card): nothing that could reach
    // outside the folder.
    static final Pattern NAME = Pattern.compile("[a-z0-9][a-z0-9-]{0,80}\\.(png|gif|mp4)");
    static final int LIMIT = 32 * 1024 * 1024;

    static String type(String name) {
        return name.endsWith(".gif") ? "image/gif" : name.endsWith(".mp4") ? "video/mp4" : "image/png";
    }

    static File folder(android.content.Context context) {
        File folder = new File(context.getCacheDir(), "share");
        folder.mkdirs();
        return folder;
    }

    static byte[] picture(String base64, String name) {
        byte[] bytes = Base64.decode(base64, Base64.DEFAULT);
        // Only what the name says (a PNG, a GIF or an MP4), and not an outsized one.
        if (bytes.length > LIMIT || bytes.length < 12) return null;
        boolean png = bytes[0] == (byte) 0x89 && bytes[1] == 'P' && bytes[2] == 'N' && bytes[3] == 'G';
        boolean gif = bytes[0] == 'G' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == '8';
        boolean mp4 = bytes[4] == 'f' && bytes[5] == 't' && bytes[6] == 'y' && bytes[7] == 'p';
        String type = type(name);
        if (type.equals("image/gif") ? !gif : type.equals("video/mp4") ? !mp4 : !png) return null;
        return bytes;
    }

    /** What the page calls. Its methods run on a WebView thread, so starting the share sheet goes to the main one. */
    public static final class Bridge {
        private final Activity activity;

        Bridge(Activity activity) { this.activity = activity; }

        @JavascriptInterface
        public boolean share(String base64, String name, String title) {
            if (!NAME.matcher(name).matches()) return false;
            byte[] bytes = picture(base64, name);
            if (bytes == null) return false;
            File folder = folder(activity);
            File[] old = folder.listFiles();
            if (old != null) for (File file : old) file.delete();
            try (OutputStream out = new FileOutputStream(new File(folder, name))) {
                out.write(bytes);
            } catch (Exception e) {
                return false;
            }
            Intent send = new Intent(Intent.ACTION_SEND);
            send.setType(type(name));
            send.putExtra(Intent.EXTRA_STREAM, Uri.parse("content://" + AUTHORITY + "/" + name));
            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            Intent chooser = Intent.createChooser(send, title == null || title.isEmpty() ? "Share" : title);
            activity.runOnUiThread(() -> activity.startActivity(chooser));
            return true;
        }

        /** Saves it in Pictures/Tokenmeter (a video in Movies/Tokenmeter); returns where, or "" when it couldn't. */
        @JavascriptInterface
        public String save(String base64, String name) {
            if (!NAME.matcher(name).matches()) return "";
            byte[] bytes = picture(base64, name);
            if (bytes == null) return "";
            try {
                if (Build.VERSION.SDK_INT >= 29) {
                    ContentValues values = new ContentValues();
                    values.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
                    boolean video = type(name).equals("video/mp4");
                    String place = (video ? Environment.DIRECTORY_MOVIES : Environment.DIRECTORY_PICTURES) + "/Tokenmeter";
                    values.put(MediaStore.MediaColumns.MIME_TYPE, type(name));
                    values.put(MediaStore.MediaColumns.RELATIVE_PATH, place);
                    Uri made = activity.getContentResolver().insert(
                            video ? MediaStore.Video.Media.EXTERNAL_CONTENT_URI : MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
                    if (made == null) return "";
                    try (OutputStream out = activity.getContentResolver().openOutputStream(made)) {
                        if (out == null) return "";
                        out.write(bytes);
                    }
                    return place + "/" + name;
                }
                // Android 8 and 9: the app's own pictures folder, which needs no permission.
                File folder = new File(activity.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "Tokenmeter");
                folder.mkdirs();
                File file = new File(folder, name);
                try (OutputStream out = new FileOutputStream(file)) {
                    out.write(bytes);
                }
                return file.getPath();
            } catch (Exception e) {
                return "";
            }
        }
    }

    // MARK: The provider: read-only, the share folder only.

    private File file(Uri uri) throws FileNotFoundException {
        String name = uri.getLastPathSegment();
        if (name == null || !NAME.matcher(name).matches()) throw new FileNotFoundException();
        File file = new File(folder(getContext()), name);
        if (!file.isFile()) throw new FileNotFoundException();
        return file;
    }

    @Override public boolean onCreate() { return true; }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        if (!"r".equals(mode)) throw new FileNotFoundException();
        return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override public String getType(Uri uri) {
        String name = uri.getLastPathSegment();
        return name == null ? "image/png" : type(name);
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
        File file;
        try { file = file(uri); } catch (FileNotFoundException e) { return null; }
        String[] columns = { OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE };
        MatrixCursor cursor = new MatrixCursor(columns, 1);
        cursor.addRow(new Object[] { file.getName(), file.length() });
        return cursor;
    }

    @Override public Uri insert(Uri uri, ContentValues values) { return null; }
    @Override public int delete(Uri uri, String selection, String[] selectionArgs) { return 0; }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) { return 0; }
}
