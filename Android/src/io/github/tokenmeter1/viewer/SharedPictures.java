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
    // "tokenmeter-room-26-nov-2026.png" and the like: nothing that could reach outside the folder.
    static final Pattern NAME = Pattern.compile("[a-z0-9][a-z0-9-]{0,80}\\.png");
    static final int LIMIT = 16 * 1024 * 1024;

    static File folder(android.content.Context context) {
        File folder = new File(context.getCacheDir(), "share");
        folder.mkdirs();
        return folder;
    }

    static byte[] picture(String base64) {
        byte[] bytes = Base64.decode(base64, Base64.DEFAULT);
        // Only a PNG, and not an outsized one.
        if (bytes.length > LIMIT || bytes.length < 8 || bytes[0] != (byte) 0x89 || bytes[1] != 'P' || bytes[2] != 'N' || bytes[3] != 'G') return null;
        return bytes;
    }

    /** What the page calls. Its methods run on a WebView thread, so starting the share sheet goes to the main one. */
    public static final class Bridge {
        private final Activity activity;

        Bridge(Activity activity) { this.activity = activity; }

        @JavascriptInterface
        public boolean share(String base64, String name, String title) {
            if (!NAME.matcher(name).matches()) return false;
            byte[] bytes = picture(base64);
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
            send.setType("image/png");
            send.putExtra(Intent.EXTRA_STREAM, Uri.parse("content://" + AUTHORITY + "/" + name));
            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            Intent chooser = Intent.createChooser(send, title == null || title.isEmpty() ? "Share" : title);
            activity.runOnUiThread(() -> activity.startActivity(chooser));
            return true;
        }

        /** Saves it in Pictures/Tokenmeter; returns where, or "" when it couldn't. */
        @JavascriptInterface
        public String save(String base64, String name) {
            if (!NAME.matcher(name).matches()) return "";
            byte[] bytes = picture(base64);
            if (bytes == null) return "";
            try {
                if (Build.VERSION.SDK_INT >= 29) {
                    ContentValues values = new ContentValues();
                    values.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
                    values.put(MediaStore.MediaColumns.MIME_TYPE, "image/png");
                    values.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Tokenmeter");
                    Uri made = activity.getContentResolver().insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
                    if (made == null) return "";
                    try (OutputStream out = activity.getContentResolver().openOutputStream(made)) {
                        if (out == null) return "";
                        out.write(bytes);
                    }
                    return "Pictures/Tokenmeter/" + name;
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

    @Override public String getType(Uri uri) { return "image/png"; }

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
