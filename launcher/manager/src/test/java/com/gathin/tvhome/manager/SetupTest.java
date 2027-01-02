package com.gathin.tvhome.manager;

import static org.junit.Assert.*;

import org.junit.Test;

import java.io.ByteArrayInputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.Arrays;
import java.util.Collections;
import java.util.Map;

public class SetupTest {
    @Test public void readsAList() {
        Map<String, String> list = Setup.parse(Arrays.asList("# head", "", "com.a.b      # Name, more", "  # com.kept  # KEPT", "com.c", "bad;rm"));
        assertEquals("{com.a.b=Name, more, com.c=com.c}", list.toString());
    }

    @Test public void theSoundbarUpdaterIsInNoList() throws Exception {
        String manifest = new String(Files.readAllBytes(Paths.get("src/main/AndroidManifest.xml")));
        for (String dir : new String[]{"generic", "tcl-c8l"}) {
            Path batches = Paths.get("../../work/" + dir + "/batches");
            try (java.util.stream.Stream<Path> files = Files.list(batches)) {
                for (Path f : (Iterable<Path>) files::iterator) {
                    Map<String, String> list = Setup.parse(Files.readAllLines(f));
                    assertFalse(f.toString(), list.isEmpty());
                    assertFalse(list.containsKey("com.tcl.UpdatePeripheral"));
                    if (f.getFileName().toString().matches("0[67].*")) continue;   // never in the question
                    for (String pkg : list.keySet()) {
                        assertTrue(pkg + " is missing in the manifest's queries", manifest.contains('"' + pkg + '"'));
                    }
                }
            }
        }
    }

    @Test public void findsNetworksOfTheWizard() {
        String dump = "ID: 0 SSID: \"home 5G\"\ncname=com.google.android.tungsten.setupwraith\n"
                + "ID: 1 SSID: \"other\"\ncname=android.uid.system:1000\ncname=com.google.android.tungsten.setupwraith";
        assertEquals(Collections.singletonList("home 5G"), Setup.ownedBy("com.google.android.tungsten.setupwraith", dump));
    }

    @Test public void theCertificateIsValid() throws Exception {
        KeyPairGenerator g = KeyPairGenerator.getInstance("RSA");
        g.initialize(2048);
        KeyPair pair = g.generateKeyPair();
        X509Certificate cert = (X509Certificate) CertificateFactory.getInstance("X.509")
                .generateCertificate(new ByteArrayInputStream(Adb.selfSigned(pair)));
        cert.verify(pair.getPublic());
        cert.checkValidity();
    }
}
