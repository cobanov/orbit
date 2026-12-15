package dev.cobanov.orbit;

import androidx.activity.ComponentActivity;
import androidx.activity.OnBackPressedCallback;
import android.content.*;
import android.database.Cursor;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import android.net.Uri;
import android.os.Bundle;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.util.Base64;
import android.widget.FrameLayout;
import android.webkit.*;
import android.widget.Toast;
import java.io.*;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import org.json.*;

public final class MainActivity extends ComponentActivity {
    private static final String HOST = "appassets.androidplatform.net";
    private final Map<String,Uri> incoming = new ConcurrentHashMap<>();
    private WebView view;
    private boolean ready;
    private ValueCallback<Uri[]> picker;

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        view = new WebView(this);
        // WebView draws across its own padding on edge-to-edge Android versions.
        // Inset its parent so both the WebGL canvas and the touch targets fit.
        FrameLayout safeArea = new FrameLayout(this);
        safeArea.setBackgroundColor(0xff0e1012);
        safeArea.addView(view);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        setContentView(safeArea);
        androidx.core.view.WindowInsetsControllerCompat bars = WindowCompat.getInsetsController(getWindow(), safeArea);
        bars.setAppearanceLightStatusBars(false);
        bars.setAppearanceLightNavigationBars(false);
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override public void handleOnBackPressed() {
                view.evaluateJavascript("window.orbitBack?.()", result -> {
                    if (!"true".equals(result)) finish();
                });
            }
        });
        ViewCompat.setOnApplyWindowInsetsListener(safeArea, (v, insets) -> {
            Insets b = insets.getInsets(WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
            v.setPadding(b.left, b.top, b.right, b.bottom);
            return insets;
        });
        WebSettings settings = view.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        view.addJavascriptInterface(new Snapshots(), "OrbitAndroid");
        view.setWebViewClient(new WebViewClient() {
            @Override public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest req) {
                Uri u = req.getUrl();
                if ("https".equals(u.getScheme()) && HOST.equals(u.getAuthority()) && !u.getPath().isEmpty()) {
                    String path = u.getPath().substring(1);
                    try {
                        Uri file = incoming.remove(path);
                        if (file != null)
                            return response("application/octet-stream",getContentResolver().openInputStream(file));
                        if (!path.contains("..") && path.matches("[a-zA-Z0-9_./-]+"))
                            return response(mime(path),getAssets().open(path));
                    } catch (IOException | SecurityException ignored) {}
                }
                return new WebResourceResponse("text/plain","UTF-8",404,"Not found",null,null);
            }
            @Override public boolean shouldOverrideUrlLoading(WebView v,WebResourceRequest request) {
                String url = request.getUrl().toString();
                boolean external = url.equals("https://x.com/mertcobanov")
                        || url.equals("https://github.com/cobanov")
                        || url.equals("mailto:mertcobanov@gmail.com")
                        || url.matches("https://orbit[.]cobanov[.]dev/(privacy|support|license)");
                if (external && request.hasGesture())
                    try { startActivity(new Intent(Intent.ACTION_VIEW,request.getUrl())); }
                    catch (ActivityNotFoundException ignored) {}
                return true;
            }
            @Override public void onPageFinished(WebView v,String url) {
                ready = true;
                consume(getIntent());
            }
        });
        view.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> cb, FileChooserParams params) {
                if (picker != null) picker.onReceiveValue(null);
                picker = cb;
                startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),1);
                return true;
            }
        });
        view.loadUrl("https://"+HOST+"/index.html");
    }

    private static WebResourceResponse response(String mime,InputStream data) {
        return new WebResourceResponse(mime,null,data);
    }

    private static String mime(String name) {
        if (name.endsWith(".js")) return "text/javascript";
        if (name.endsWith(".wasm")) return "application/wasm";
        String result = java.net.URLConnection.guessContentTypeFromName(name);
        return result == null ? "application/octet-stream" : result;
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        if (ready) consume(intent);
    }

    @Override protected void onActivityResult(int request,int result,Intent data) {
        super.onActivityResult(request,result,data);
        if (request == 1 && picker != null) {
            picker.onReceiveValue(null);
            picker = null;
            if (result == RESULT_OK && data != null) consume(data);
        }
    }

    private void consume(Intent intent) {
        if (intent == null) return;
        Set<Uri> files = new LinkedHashSet<>();
        if (intent.getData()!=null) files.add(intent.getData());
        ClipData clips = intent.getClipData();
        if (clips != null) {
            for (int i=0;i<clips.getItemCount();i++) files.add(clips.getItemAt(i).getUri());
        } else if (Intent.ACTION_SEND.equals(intent.getAction())) {
            Object uri = intent.getParcelableExtra(Intent.EXTRA_STREAM);
            if (uri instanceof Uri) files.add((Uri)uri);
        } else if (Intent.ACTION_SEND_MULTIPLE.equals(intent.getAction())) {
            ArrayList<?> uris = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM);
            if (uris != null) for (Object file:uris) if (file instanceof Uri) files.add((Uri)file);
        }
        if (intent == getIntent()) setIntent(new Intent());
        files.removeIf(file -> file == null || !"content".equals(file.getScheme()));
        if (files.isEmpty()) return;
        if (files.size() > 256) {
            Toast.makeText(this, "Select up to 256 files or open a ZIP.", Toast.LENGTH_LONG).show();
            return;
        }
        new Thread(() -> {
            JSONArray list = new JSONArray();
            for (Uri file:files) {
                try (Cursor cursor=getContentResolver().query(file,new String[]{OpenableColumns.DISPLAY_NAME},null,null,null)) {
                    if (cursor == null || !cursor.moveToFirst()) continue;
                    String path = "imports/"+UUID.randomUUID();
                    list.put(new JSONObject().put("name",cursor.getString(0)).put("path",path));
                    incoming.put(path,file);
                } catch (RuntimeException | JSONException ignored) {}
            }
            runOnUiThread(() -> view.evaluateJavascript("window.orbitOpen("+list+")",null));
        }).start();
    }

    final class Snapshots {
        @JavascriptInterface public void save(String encoded) {
            if (encoded.length()>32000000 || !encoded.startsWith("iVBORw0KGgo")) return;
            ContentValues row = new ContentValues();
            row.put(MediaStore.MediaColumns.DISPLAY_NAME,"orbit-"+System.currentTimeMillis()+".png");
            row.put(MediaStore.MediaColumns.MIME_TYPE,"image/png");
            Uri target = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI,row);
            if (target == null) return;
            try (OutputStream out=getContentResolver().openOutputStream(target)) {
                out.write(Base64.decode(encoded,Base64.DEFAULT));
                runOnUiThread(()->Toast.makeText(MainActivity.this,"Downloads / orbit",Toast.LENGTH_SHORT).show());
            } catch (IOException | IllegalArgumentException e) { getContentResolver().delete(target,null,null); }
        }
    }

    @Override protected void onDestroy() {
        view.destroy();
        super.onDestroy();
    }
}
