package com.gathin.tvhome.manager;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.util.Log;

/** Takes the pairing code from the launcher, and pairs while Settings is still on screen: leaving it ends the code. */
public class PairProvider extends ContentProvider {
    @Override
    public Bundle call(String method, String code, Bundle extras) {
        Context ctx = getContext();
        int caller = Binder.getCallingUid();
        if (ctx.getPackageManager().checkSignatures(caller, android.os.Process.myUid()) != PackageManager.SIGNATURE_MATCH) {
            throw new SecurityException("not open to uid " + caller);
        }
        if (!"pair".equals(method) || code == null || extras == null) return null;
        Bundle result = new Bundle();
        try {
            Adb.get(ctx).pairWith(extras.getString("host"), extras.getInt("port"), code);
            result.putBoolean("paired", true);
        } catch (Exception e) {
            Log.w("LauncherManager", "pairing", e);
        }
        return result;
    }

    @Override public boolean onCreate() { return true; }
    @Override public Cursor query(Uri u, String[] p, String s, String[] a, String o) { return null; }
    @Override public String getType(Uri uri) { return null; }
    @Override public Uri insert(Uri uri, ContentValues values) { return null; }
    @Override public int delete(Uri uri, String s, String[] a) { return 0; }
    @Override public int update(Uri uri, ContentValues v, String s, String[] a) { return 0; }
}
