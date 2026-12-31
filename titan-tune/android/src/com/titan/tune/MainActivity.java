package com.titan.tune;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.CompoundButton;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;

import java.io.File;
import java.io.FileInputStream;

public class MainActivity extends Activity {
    static {
        System.loadLibrary("titan_tune");
    }

    private static native int nativeSetEnabled(boolean enable);
    private static native int nativeSync();
    private static native boolean nativeModulePresent();

    private static final String PUB_DIR = "/data/local/tmp/titantune";
    private static final int BG = 0xFF0B0E12;
    private static final int CARD = 0xFF151A21;
    private static final int ACCENT = 0xFFFFB74D;
    private static final int TEXT = 0xFFECEFF1;
    private static final int MUTED = 0xFF90A4AE;

    private Switch toggle;
    private TextView statusView;
    private TextView hintView;
    private boolean updating = false;
    private boolean syncTried = false;
    private final Handler handler = new Handler(Looper.getMainLooper());

    private final Runnable refresher = new Runnable() {
        @Override
        public void run() {
            refresh();
            handler.postDelayed(this, 2000);
        }
    };

    private int dp(float v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Window w = getWindow();
        w.setStatusBarColor(BG);
        w.setNavigationBarColor(BG);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(BG);
        root.setPadding(dp(20), dp(24), dp(20), dp(16));

        TextView title = new TextView(this);
        title.setText("TitanTune");
        title.setTextColor(ACCENT);
        title.setTextSize(28f);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView sub = new TextView(this);
        sub.setText("Titan Hybrid Kernel · OnePlus 7 Pro · OOS 12.1");
        sub.setTextColor(MUTED);
        sub.setTextSize(12f);
        sub.setPadding(0, dp(2), 0, dp(18));
        root.addView(sub);

        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundColor(CARD);
        card.setPadding(dp(16), dp(12), dp(16), dp(12));

        toggle = new Switch(this);
        toggle.setText("Отключить троттлинг");
        toggle.setTextColor(TEXT);
        toggle.setTextSize(18f);
        toggle.setPadding(0, dp(6), 0, dp(6));
        toggle.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
            @Override
            public void onCheckedChanged(CompoundButton buttonView, boolean isChecked) {
                if (updating) {
                    return;
                }
                applyToggle(isChecked);
            }
        });
        card.addView(toggle);

        TextView desc = new TextView(this);
        desc.setText("Отключает thermal-зоны (кроме батареи и зарядки), core_ctl, ограничения частот CPU/GPU и thermal-engine. Защита батареи остаётся штатной. LMH — аппаратный, из приложения не отключается.");
        desc.setTextColor(MUTED);
        desc.setTextSize(12f);
        desc.setPadding(0, dp(4), 0, dp(4));
        card.addView(desc);

        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        root.addView(card, cardLp);

        TextView stLabel = new TextView(this);
        stLabel.setText("Состояние");
        stLabel.setTextColor(MUTED);
        stLabel.setTextSize(12f);
        stLabel.setPadding(0, dp(18), 0, dp(6));
        root.addView(stLabel);

        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(CARD);
        scroll.setPadding(dp(12), dp(10), dp(12), dp(10));
        statusView = new TextView(this);
        statusView.setTextColor(TEXT);
        statusView.setTextSize(11f);
        statusView.setTypeface(Typeface.MONOSPACE);
        statusView.setText("загрузка...");
        scroll.addView(statusView);

        LinearLayout.LayoutParams scrollLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        root.addView(scroll, scrollLp);

        hintView = new TextView(this);
        hintView.setTextColor(MUTED);
        hintView.setTextSize(11f);
        hintView.setPadding(0, dp(10), 0, 0);
        hintView.setText("");
        root.addView(hintView);

        setContentView(root);
    }

    private String readFile(File f) {
        if (f == null || !f.exists()) {
            return null;
        }
        try (FileInputStream in = new FileInputStream(f)) {
            byte[] buf = new byte[(int) f.length()];
            int n = in.read(buf);
            if (n <= 0) {
                return "";
            }
            return new String(buf, 0, n, "UTF-8");
        } catch (Exception e) {
            return null;
        }
    }

    private String readStateFile(String name) {
        String v = readFile(new File(getFilesDir(), name));
        if (v != null && v.length() > 0) {
            return v;
        }
        return readFile(new File(PUB_DIR, name));
    }

    private void refresh() {
        String state = readStateFile("state");
        String st = readStateFile("status.txt");
        if (state == null) {
            if (!nativeModulePresent()) {
                hintView.setText("Модуль TitanTune не активен: установите модуль в KernelSU.");
            } else if (!syncTried) {
                syncTried = true;
                hintView.setText("Запрос root в KernelSU...");
                new Thread(new Runnable() {
                    @Override
                    public void run() {
                        try {
                            nativeSync();
                        } catch (Throwable ignored) {
                        }
                        handler.postDelayed(new Runnable() {
                            @Override
                            public void run() {
                                refresh();
                            }
                        }, 500);
                    }
                }).start();
            } else {
                hintView.setText("Нет доступа к статусу: разрешите root для TitanTune в KernelSU.");
            }
            statusView.setText("нет данных");
            return;
        }
        boolean on = state.trim().equals("on");
        updating = true;
        toggle.setChecked(on);
        updating = false;
        statusView.setText(st != null && st.length() > 0 ? st : "(нет статуса)");
        hintView.setText(on
                ? "Троттлинг отключён. Батарея и зарядка — штатно."
                : "Троттлинг штатный.");
    }

    private void applyToggle(final boolean want) {
        toggle.setEnabled(false);
        statusView.setText("Применяется...");
        new Thread(new Runnable() {
            @Override
            public void run() {
                final int rc;
                try {
                    rc = nativeSetEnabled(want);
                } catch (Throwable t) {
                    handler.post(new Runnable() {
                        @Override
                        public void run() {
                            toggle.setEnabled(true);
                            Toast.makeText(MainActivity.this, "Ошибка: " + t, Toast.LENGTH_LONG).show();
                            refresh();
                        }
                    });
                    return;
                }
                handler.post(new Runnable() {
                    @Override
                    public void run() {
                        toggle.setEnabled(true);
                        if (rc != 0) {
                            String msg = rc == -2
                                    ? "Не удалось запустить su: проверьте root в KernelSU"
                                    : "Ошибка применения (код " + rc + ")";
                            Toast.makeText(MainActivity.this, msg, Toast.LENGTH_LONG).show();
                        }
                        handler.postDelayed(new Runnable() {
                            @Override
                            public void run() {
                                refresh();
                            }
                        }, 400);
                    }
                });
            }
        }).start();
    }

    @Override
    protected void onResume() {
        super.onResume();
        syncTried = false;
        handler.post(refresher);
    }

    @Override
    protected void onPause() {
        super.onPause();
        handler.removeCallbacks(refresher);
    }
}
