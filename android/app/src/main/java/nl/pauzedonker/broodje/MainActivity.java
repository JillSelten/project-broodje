package nl.pauzedonker.broodje;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.PendingIntent;
import android.content.Intent;
import android.content.pm.PackageInstaller;
import java.io.OutputStream;
import android.net.Uri;
import android.nfc.NdefMessage;
import android.nfc.NdefRecord;
import android.nfc.NfcAdapter;
import android.nfc.tech.Ndef;
import android.os.Bundle;
import android.Manifest;
import android.content.pm.PackageManager;
import android.webkit.JavascriptInterface;
import android.webkit.PermissionRequest;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Toont de PauzePraat-web-app en voegt toe wat een website niet kan: NFC-stickers lezen en de telefoon vastzetten op deze app. */
public class MainActivity extends Activity {
    private static final Pattern TIK = Pattern.compile("#tik-([a-z0-9-]+)");
    private WebView web;
    private NfcAdapter nfc;
    private String pendingJs;
    private boolean pageReady;
    private PermissionRequest camWait; // cameravraag van de kantine-scanner, wacht op Android-toestemming

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        nfc = NfcAdapter.getDefaultAdapter(this);
        web = new WebView(this);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true); // punten en vouchers staan in localStorage
        web.addJavascriptInterface(new Bridge(), "Android");
        web.setWebViewClient(new WebViewClient() {
            @Override public void onPageFinished(WebView v, String url) {
                pageReady = true;
                if (pendingJs != null) { web.evaluateJavascript(pendingJs, null); pendingJs = null; }
            }
        });
        // camera voor de QR-scanner in kantine-modus
        web.setWebChromeClient(new WebChromeClient() {
            @Override public void onPermissionRequest(PermissionRequest r) {
                runOnUiThread(() -> {
                    if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) r.grant(r.getResources());
                    else { camWait = r; requestPermissions(new String[]{Manifest.permission.CAMERA}, 1); }
                });
            }
        });
        setContentView(web);
        handle(getIntent());
        load(); // geen automatische download meer: updaten alleen via de knop, na akkoord
    }

    /** Toont de nieuwste gedownloade versie (anders die uit de APK), op hetzelfde adres zodat localStorage met de punten blijft. */
    private void load() {
        pageReady = false;
        try {
            if (cached().exists()) {
                String html = new String(java.nio.file.Files.readAllBytes(cached().toPath()), "UTF-8");
                // na een nieuwe APK kan de ingebouwde versie nieuwer zijn dan de oude download: dan die
                if (newer(version(html), version(asset()))) {
                    web.loadDataWithBaseURL(APP, html, "text/html", "utf-8", APP);
                    return;
                }
                cached().delete();
            }
        } catch (IOException ignored) {}
        web.loadUrl(APP);
    }

    private static final String APP = "file:///android_asset/index.html";
    private static final String UPDATE_URL = "https://jillselten.github.io/project-broodje/index.html";

    private File cached() { return new File(getFilesDir(), "index.html"); }

    private String asset() throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (InputStream in = getAssets().open("index.html")) {
            byte[] buf = new byte[16384];
            for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
        }
        return out.toString("UTF-8");
    }

    private static final Pattern VER = Pattern.compile("const VERSION = '([\\d.]+)'");
    static String version(String html) { Matcher m = VER.matcher(html); return m.find() ? m.group(1) : "0"; }

    /** Is versie a nieuwer dan b? ("5.10" > "5.9") */
    static boolean newer(String a, String b) {
        String[] x = a.split("\\."), y = b.split("\\.");
        for (int i = 0; i < Math.max(x.length, y.length); i++) {
            int p = i < x.length ? Integer.parseInt(x[i]) : 0, q = i < y.length ? Integer.parseInt(y[i]) : 0;
            if (p != q) return p > q;
        }
        return false;
    }

    /** @return "nieuw", "zelfde" of "fout" */
    private String fetchUpdate() {
        try {
            HttpURLConnection c = (HttpURLConnection) new URL(UPDATE_URL + "?t=" + System.currentTimeMillis()).openConnection();
            c.setConnectTimeout(8000);
            c.setReadTimeout(15000);
            if (c.getResponseCode() != 200) return "fout";
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            try (InputStream in = c.getInputStream()) {
                byte[] buf = new byte[16384];
                for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
            }
            String html = out.toString("UTF-8");
            if (!html.contains("name=\"app-id\" content=\"pauzepraat\"") || !html.trim().endsWith("</html>")) return "fout"; // half of verkeerd bestand: negeren
            byte[] now = out.toByteArray();
            if (cached().exists() && java.util.Arrays.equals(now, java.nio.file.Files.readAllBytes(cached().toPath()))) return "zelfde";
            File tmp = new File(getFilesDir(), "index.tmp");
            try (FileOutputStream f = new FileOutputStream(tmp)) { f.write(now); }
            return tmp.renameTo(cached()) ? "nieuw" : "fout";
        } catch (Exception e) {
            return "fout";
        }
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] res) {
        if (camWait == null) return;
        if (res.length > 0 && res[0] == PackageManager.PERMISSION_GRANTED) camWait.grant(camWait.getResources()); else camWait.deny();
        camWait = null;
    }

    /** Sticker getikt of inloglink geopend terwijl de app dicht was of op de achtergrond stond. */
    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (INSTALL.equals(intent.getAction())) { installResult(intent); return; }
        handle(intent);
    }

    private void handle(Intent i) {
        String data = i == null ? null : i.getDataString();
        if (data == null) return;
        if (data.startsWith("pauzepraat://login")) js("window.broodjeLogin&&broodjeLogin(" + org.json.JSONObject.quote(data) + ")");
        else { String id = match(data); if (id != null) send(id); }
    }

    private static final String INSTALL = "nl.pauzedonker.broodje.INSTALL";
    private static final String APK_URL = "https://github.com/JillSelten/project-broodje/releases/latest/download/PauzePraat.apk";

    /** Nieuwste APK downloaden in een installatiesessie; Android vraagt daarna zelf "Installeren?". */
    private void installApk() {
        new Thread(() -> {
            try {
                PackageInstaller pi = getPackageManager().getPackageInstaller();
                int id = pi.createSession(new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL));
                try (PackageInstaller.Session ses = pi.openSession(id)) {
                    HttpURLConnection c = (HttpURLConnection) new URL(APK_URL).openConnection();
                    c.setInstanceFollowRedirects(true);
                    c.setConnectTimeout(10000);
                    c.setReadTimeout(30000);
                    if (c.getResponseCode() != 200) throw new IOException("http " + c.getResponseCode());
                    try (InputStream in = c.getInputStream(); OutputStream out = ses.openWrite("app.apk", 0, -1)) {
                        byte[] buf = new byte[65536];
                        for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
                        ses.fsync(out);
                    }
                    Intent back = new Intent(this, MainActivity.class).setAction(INSTALL);
                    PendingIntent p = PendingIntent.getActivity(this, 7, back, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_MUTABLE);
                    ses.commit(p.getIntentSender());
                }
            } catch (Exception e) {
                runOnUiThread(() -> js("window.apkDone&&apkDone('fout')"));
            }
        }).start();
    }

    /** Antwoord van Android op de installatiesessie. */
    private void installResult(Intent i) {
        int st = i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
        if (st == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            Intent ask = i.getParcelableExtra(Intent.EXTRA_INTENT);
            if (ask != null) { startActivity(ask); return; }
        }
        if (st != PackageInstaller.STATUS_SUCCESS) js("window.apkDone&&apkDone('" + (st == PackageInstaller.STATUS_FAILURE_ABORTED ? "stop" : "fout") + "')");
    }

    private void js(String code) {
        if (!pageReady) { pendingJs = code; return; }
        web.evaluateJavascript(code, null);
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (nfc == null) return;
        nfc.enableReaderMode(this, tag -> {
            Ndef ndef = Ndef.get(tag);
            NdefMessage msg = ndef == null ? null : ndef.getCachedNdefMessage();
            if (msg == null) return;
            for (NdefRecord r : msg.getRecords()) {
                Uri u = r.toUri();
                String id = u == null ? null : match(u.toString());
                if (id != null) { runOnUiThread(() -> send(id)); return; }
            }
        }, NfcAdapter.FLAG_READER_NFC_A | NfcAdapter.FLAG_READER_NFC_B | NfcAdapter.FLAG_READER_NFC_F | NfcAdapter.FLAG_READER_NFC_V, null);
    }

    @Override
    protected void onPause() {
        super.onPause();
        if (nfc != null) nfc.disableReaderMode(this);
    }

    static String match(String url) {
        Matcher m = TIK.matcher(url);
        return m.find() ? m.group(1) : null;
    }

    private void send(String id) {
        // id komt alleen door de regex [a-z0-9-], dus veilig om in JS te zetten
        js("window.broodjeTag&&broodjeTag('" + id + "')");
    }

    /** Functies die de web-app aanroept als window.Android. */
    class Bridge {
        @JavascriptInterface public void pin() { runOnUiThread(() -> { try { startLockTask(); } catch (Exception ignored) {} }); }
        @JavascriptInterface public void unpin() { runOnUiThread(() -> { try { stopLockTask(); } catch (Exception ignored) {} }); }
        @JavascriptInterface public boolean isPinned() {
            ActivityManager am = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
            return am.getLockTaskModeState() != ActivityManager.LOCK_TASK_MODE_NONE;
        }
        @JavascriptInterface public boolean hasNfc() { return nfc != null && nfc.isEnabled(); }
        /** Staat de telefoon in donkere modus? De WebView geeft dat zelf niet door (app-thema is licht). */
        @JavascriptInterface public boolean isDark() { return (getResources().getConfiguration().uiMode & android.content.res.Configuration.UI_MODE_NIGHT_MASK) == android.content.res.Configuration.UI_MODE_NIGHT_YES; }
        /** versionCode van deze APK, zodat de web-app weet of er een nieuwere app is. */
        @JavascriptInterface public int apkVersion() {
            try { return getPackageManager().getPackageInfo(getPackageName(), 0).versionCode; } catch (Exception e) { return 0; }
        }
        @JavascriptInterface public void installApk() { MainActivity.this.installApk(); }
        /** Na "Updaten" in de app: ophalen en de nieuwe versie laden. */
        @JavascriptInterface public void update() {
            new Thread(() -> {
                String r = fetchUpdate();
                runOnUiThread(() -> {
                    if (r.equals("fout")) web.evaluateJavascript("window.updateDone&&updateDone('fout')", null);
                    else load();
                });
            }).start();
        }
    }
}
