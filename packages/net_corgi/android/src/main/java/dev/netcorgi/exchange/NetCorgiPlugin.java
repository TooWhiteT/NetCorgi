package dev.netcorgi.exchange;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Intent;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/** 仅在调试引擎注册文档选择器。目录授权只用于本轮新建文件。 */
public final class NetCorgiPlugin implements FlutterPlugin, ActivityAware,
        MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    /** 交换文件的 UTF-8 字节上限。 */
    private static final int LIMIT = 4 * 1024 * 1024;
    /** 当前选择器占用的请求码。 */
    private static final int PICK = 0x4e43;
    /** 平台调用的主线程。 */
    private final Handler main = new Handler(Looper.getMainLooper());
    /** 仅在调试引擎启动的串行文件任务。 */
    private ExecutorService io;
    /** 引擎持有的通道。 */
    private MethodChannel channel;
    /** 仅在前台宿主可用时持有。 */
    private ActivityPluginBinding host;
    /** 等待选择器返回的唯一调用。 */
    private MethodChannel.Result pending;
    /** 当前请求是否选择文件夹。 */
    private boolean folder;
    /** 暂存尚待确认的目录，绝不接受 Dart 传入的任意路径。 */
    private Uri directory;
    /** 该目录的一次性凭证。 */
    private String token;

    /** 正式构建不建立文件通道。 */
    @Override public void onAttachedToEngine(FlutterPluginBinding engine) {
        // Flutter 的 profile 变体也可能启用 DEBUG，必须同时检查实际构建类型。
        if (!BuildConfig.DEBUG || !"debug".equals(BuildConfig.BUILD_TYPE)) return;
        io = Executors.newSingleThreadExecutor();
        channel = new MethodChannel(engine.getBinaryMessenger(), "dev.netcorgi/mock");
        channel.setMethodCallHandler(this);
    }

    /** 引擎销毁时取消未交付的结果并停止文件任务。 */
    @Override public void onDetachedFromEngine(FlutterPluginBinding engine) {
        onDetachedFromActivity();
        if (channel != null) channel.setMethodCallHandler(null);
        channel = null;
        if (io != null) io.shutdownNow();
    }

    /** 只监听本插件发出的系统选择。 */
    @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
        if (channel == null) return;
        host = binding;
        host.addActivityResultListener(this);
    }

    /** 配置变化时解除旧页面监听，保留正在选择的请求。 */
    @Override public void onDetachedFromActivityForConfigChanges() {
        if (host != null) host.removeActivityResultListener(this);
        host = null;
    }

    /** 旋转后继续接收原请求的系统回调。 */
    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    /** 离开宿主时结束等待并丢弃目录授权。 */
    @Override public void onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges();
        if (pending != null) pending.success(null);
        pending = null;
        directory = null;
        token = null;
    }

    /** 先取得用户选择，写入前必须在 Dart 一侧重新复核预览。 */
    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if ("discard".equals(call.method) || "write".equals(call.method)) {
            if (directory == null || !token.equals(call.argument("token"))) {
                result.error("expired", null, null);
                return;
            }
            Uri target = directory;
            directory = null;
            token = null;
            if ("discard".equals(call.method)) {
                result.success(null);
                return;
            }
            byte[] data = call.argument("bytes");
            if (host == null || data == null || data.length > LIMIT) {
                result.error("unavailable", null, null);
                return;
            }
            transfer(target, data, result);
            return;
        }
        if (!"pick".equals(call.method) && !"folder".equals(call.method)) {
            result.notImplemented();
            return;
        }
        if (pending != null || directory != null || host == null) {
            result.error("unavailable", null, null);
            return;
        }
        folder = "folder".equals(call.method);
        Intent intent = new Intent(folder ? Intent.ACTION_OPEN_DOCUMENT_TREE : Intent.ACTION_OPEN_DOCUMENT);
        if (!folder) intent.addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
        pending = result;
        try {
            host.getActivity().startActivityForResult(intent, PICK);
        } catch (RuntimeException error) {
            pending = null;
            result.error("unavailable", null, null);
        }
    }

    /** 取消时不读取内容，选目录后只交付凭证。 */
    @Override public boolean onActivityResult(int code, int status, Intent intent) {
        if (code != PICK || pending == null) return false;
        MethodChannel.Result result = pending;
        pending = null;
        Uri uri = intent == null ? null : intent.getData();
        if (status != Activity.RESULT_OK) {
            result.success(null);
        } else if (uri == null || !"content".equals(uri.getScheme())) {
            result.error("invalid_selection", null, null);
        } else if (folder) {
            directory = uri;
            token = UUID.randomUUID().toString();
            result.success(token);
        } else {
            transfer(uri, null, result);
        }
        return true;
    }

    /** 在后台线程执行有界读写，错误不附带文件名、内容或平台异常。 */
    private void transfer(Uri uri, byte[] data, MethodChannel.Result result) {
        ContentResolver resolver = host.getActivity().getApplicationContext().getContentResolver();
        io.execute(() -> {
            try {
                Object value = data == null ? read(resolver, uri) : write(resolver, uri, data);
                main.post(() -> { if (channel != null) result.success(value); });
            } catch (Exception failure) {
                String code = failure instanceof TooLarge ? "file_too_large" : "io";
                main.post(() -> { if (channel != null) result.error(code, null, null); });
            }
        });
    }

    /** 只用于区分超限与普通读取异常。 */
    private static final class TooLarge extends IOException {}

    /** 不信任提供方报告的大小，最多读取上限加一字节。 */
    private static byte[] read(ContentResolver resolver, Uri uri) throws IOException {
        try (InputStream input = resolver.openInputStream(uri)) {
            if (input == null) throw new IOException();
            ByteArrayOutputStream output = new ByteArrayOutputStream();
            byte[] chunk = new byte[16384];
            while (!Thread.currentThread().isInterrupted()) {
                int count = input.read(chunk, 0, Math.min(chunk.length, LIMIT + 1 - output.size()));
                if (count < 0) return output.toByteArray();
                if (count == 0) throw new IOException();
                if (output.size() + count > LIMIT) throw new TooLarge();
                output.write(chunk, 0, count);
            }
            throw new IOException();
        }
    }

    /** 在所选目录新建随机命名的文档，失败时只清理本次创建的文件。 */
    private static boolean write(ContentResolver resolver, Uri tree, byte[] data) throws Exception {
        Uri parent = DocumentsContract.buildDocumentUriUsingTree(tree,
                DocumentsContract.getTreeDocumentId(tree));
        Uri created = DocumentsContract.createDocument(resolver, parent, "application/json",
                "mock-" + UUID.randomUUID() + ".netcorgi.json");
        if (created == null) throw new IOException();
        try (OutputStream stream = resolver.openOutputStream(created, "w")) {
            if (stream == null) throw new IOException();
            stream.write(data);
            stream.flush();
        } catch (Exception error) {
            DocumentsContract.deleteDocument(resolver, created);
            throw error;
        }
        return true;
    }
}
