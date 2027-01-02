package com.gathin.tvhome.manager;

import android.Manifest;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.provider.Settings;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import android.util.Log;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.math.BigInteger;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

import io.github.muntashirakon.adb.AbsAdbConnectionManager;
import io.github.muntashirakon.adb.AdbStream;
import io.github.muntashirakon.adb.android.AdbMdns;

/** ADB to the TV this app runs on, and to no other device. */
final class Adb extends AbsAdbConnectionManager {
    private static final String TAG = "LauncherManager";
    private static final String WIFI_ADB = "adb_wifi_enabled";
    private static final String END = "@@end@@";
    private static Adb instance;

    private final Context ctx;
    private final SharedPreferences prefs;
    private final PrivateKey key;
    private final Certificate certificate;
    /** Waits for the user's answer to "Allow debugging?". */
    private Thread asking;

    static synchronized Adb get(Context ctx) throws GeneralSecurityException, IOException {
        if (instance == null) instance = new Adb(ctx.getApplicationContext());
        return instance;
    }

    private Adb(Context ctx) throws GeneralSecurityException, IOException {
        this.ctx = ctx;
        prefs = ctx.getSharedPreferences("adb", Context.MODE_PRIVATE);
        PrivateKey stored = null;
        Certificate cert = null;
        try {
            stored = loadKey();
            if (stored != null) cert = certificate(Base64.decode(prefs.getString("cert", ""), Base64.NO_WRAP));
        } catch (GeneralSecurityException | RuntimeException lost) {
            Log.w(TAG, "the saved ADB key cannot be read, making a new one", lost);
            stored = null;
        }
        if (stored == null) {
            KeyPairGenerator generator = KeyPairGenerator.getInstance("RSA");
            generator.initialize(2048);
            KeyPair pair = generator.generateKeyPair();
            byte[] der = selfSigned(pair);
            stored = pair.getPrivate();
            cert = certificate(der);
            saveKey(stored, der);
        }
        key = stored;
        certificate = cert;
        setApi(Build.VERSION.SDK_INT);
        setTimeout(60, TimeUnit.SECONDS);   // the TV may ask to allow debugging
    }

    @Override protected PrivateKey getPrivateKey() { return key; }
    @Override protected Certificate getCertificate() { return certificate; }
    @Override protected String getDeviceName() { return "Launcher Manager"; }

    // ---- connection

    void pairWith(String host, int port, String code) throws Exception {
        // The address was read off the screen: the code goes only to this TV.
        if (!isOwn(host)) throw new IOException("not this TV's address");
        pair(host, port, code);
        prefs.edit().putBoolean("paired", true).apply();
    }

    /** This app was let in once: it can come back without the user. */
    boolean known() {
        return prefs.getBoolean("paired", false);
    }

    private boolean maySwitch() {
        return ctx.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED;
    }

    /** Connects when it can be done without a pairing code; false when the user has to help first. */
    boolean connectSelf() throws IOException {
        try { return connectHere(); }
        catch (InterruptedException e) { throw new IOException(e); }
    }

    private boolean connectHere() throws InterruptedException {
        if (isConnected()) return true;
        if (Build.VERSION.SDK_INT >= 30 && known()) {
            if (maySwitch()) Settings.Global.putInt(ctx.getContentResolver(), WIFI_ADB, 1);
            if (Settings.Global.getInt(ctx.getContentResolver(), WIFI_ADB, 0) == 1) {
                InetSocketAddress at = find(AdbMdns.SERVICE_TYPE_TLS_CONNECT, 20);
                if (at != null && tryConnect(at.getHostString(), at.getPort())) return true;
            }
        }
        // ADB over the network as older TVs have it. The TV asks whether to allow this app.
        if (!open(5555)) return false;
        synchronized (this) { asking = Thread.currentThread(); }
        try {
            return tryConnect("127.0.0.1", 5555);
        } catch (InterruptedException refused) {
            drop();
            return false;
        } finally {
            synchronized (this) {
                asking = null;
                Thread.interrupted();   // came too late to matter
            }
        }
    }

    /** The TV's question was closed without an "Allow": ADB never says so, it only keeps silent. */
    synchronized void giveUp() {
        if (asking != null) asking.interrupt();
    }

    private boolean tryConnect(String host, int port) throws InterruptedException {
        try {
            if (!connect(host, port) && !isConnected()) return false;
            prefs.edit().putBoolean("paired", true).apply();
            return true;
        } catch (Exception e) {
            if (e instanceof InterruptedException) throw (InterruptedException) e;
            Log.w(TAG, "no ADB at port " + port, e);
            drop();
            return false;
        }
    }

    private static boolean open(int port) {
        try (Socket s = new Socket()) {
            s.connect(new InetSocketAddress("127.0.0.1", port), 1000);
            return true;
        } catch (IOException closed) {
            return false;
        }
    }

    private InetSocketAddress find(String service, int seconds) throws InterruptedException {
        AtomicReference<InetSocketAddress> found = new AtomicReference<>();
        CountDownLatch latch = new CountDownLatch(1);
        // AdbMdns passes on only services at this device's own addresses.
        AdbMdns mdns = new AdbMdns(ctx, service, (host, port) -> {
            if (host == null || port <= 0) return;
            found.set(new InetSocketAddress(host, port));
            latch.countDown();
        });
        mdns.start();
        try { latch.await(seconds, TimeUnit.SECONDS); }
        finally { mdns.stop(); }
        return found.get();
    }

    static boolean isOwn(String host) throws IOException {
        if (host == null || !host.matches("[0-9.]+")) return false;
        return NetworkInterface.getByInetAddress(InetAddress.getByName(host)) != null;
    }

    private void drop() {
        try { disconnect(); } catch (IOException | RuntimeException ignored) { /* gone already */ }
    }

    /** Ends the connection and closes Wireless debugging, as the last step of setup.sh asks for. */
    void shut() {
        drop();
        if (maySwitch()) Settings.Global.putInt(ctx.getContentResolver(), WIFI_ADB, 0);
    }

    /** Runs a command as the adb shell and returns what it printed, errors included. */
    String sh(String command) throws IOException {
        try (AdbStream stream = openStream("shell:{ " + command + "\n} 2>&1; echo " + END)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            while (true) {
                int n;
                try { n = stream.read(buffer, 0, buffer.length); }
                catch (IOException ended) { n = -1; }
                if (n < 0) break;
                out.write(buffer, 0, n);
                if (n == 0) break;
                if (text(out).contains(END)) break;
            }
            String text = text(out);
            int end = text.lastIndexOf(END);
            if (end < 0) throw new IOException("the connection to the TV's ADB was lost");
            return text.substring(0, end).replace("\r", "").trim();
        } catch (InterruptedException e) {
            throw new IOException(e);
        }
    }

    private static String text(ByteArrayOutputStream out) {
        return new String(out.toByteArray(), StandardCharsets.UTF_8);
    }

    // ---- this app's ADB key: encrypted with a key that stays in the Android Keystore

    private static SecretKey vault(boolean create) throws GeneralSecurityException, IOException {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!create) return (SecretKey) store.getKey("adb", null);
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder("adb", KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return generator.generateKey();
    }

    private PrivateKey loadKey() throws GeneralSecurityException, IOException {
        String sealed = prefs.getString("key", null), iv = prefs.getString("iv", null);
        SecretKey vault = sealed == null || iv == null ? null : vault(false);
        if (vault == null) return null;
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, vault, new GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP)));
        return KeyFactory.getInstance("RSA")
                .generatePrivate(new PKCS8EncodedKeySpec(cipher.doFinal(Base64.decode(sealed, Base64.NO_WRAP))));
    }

    private void saveKey(PrivateKey key, byte[] cert) throws GeneralSecurityException, IOException {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, vault(true));
        prefs.edit().clear()
                .putString("key", Base64.encodeToString(cipher.doFinal(key.getEncoded()), Base64.NO_WRAP))
                .putString("iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP))
                .putString("cert", Base64.encodeToString(cert, Base64.NO_WRAP)).commit();
    }

    private static Certificate certificate(byte[] der) throws GeneralSecurityException {
        return CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(der));
    }

    /** ADB wants the key in a certificate; Android has no public way to make one outside the Keystore. */
    static byte[] selfSigned(KeyPair pair) throws GeneralSecurityException {
        byte[] sha256Rsa = der(0x30, new byte[]{6, 9, 0x2A, (byte) 0x86, 0x48, (byte) 0x86, (byte) 0xF7, 0x0D, 1, 1, 0x0B, 5, 0});
        byte[] name = der(0x30, der(0x31, der(0x30, new byte[]{6, 3, 0x55, 4, 3},
                der(0x0C, "Launcher Manager".getBytes(StandardCharsets.US_ASCII)))));
        byte[] valid = der(0x30, der(0x17, "200101000000Z".getBytes(StandardCharsets.US_ASCII)),
                der(0x17, "491231235959Z".getBytes(StandardCharsets.US_ASCII)));
        byte[] body = der(0x30, der(0xA0, der(2, new byte[]{2})), der(2, BigInteger.ONE.toByteArray()), sha256Rsa, name,
                valid, name, pair.getPublic().getEncoded());
        Signature signer = Signature.getInstance("SHA256withRSA");
        signer.initSign(pair.getPrivate());
        signer.update(body);
        return der(0x30, body, sha256Rsa, der(3, new byte[]{0}, signer.sign()));
    }

    private static byte[] der(int tag, byte[]... parts) {
        int length = 0;
        for (byte[] part : parts) length += part.length;
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(tag);
        if (length < 0x80) out.write(length);
        else if (length < 0x100) { out.write(0x81); out.write(length); }
        else { out.write(0x82); out.write(length >> 8); out.write(length); }
        for (byte[] part : parts) out.write(part, 0, part.length);
        return out.toByteArray();
    }
}
