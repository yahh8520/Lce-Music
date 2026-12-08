package com.ryanheise.audioservice;

import android.app.Notification;
import android.app.NotificationManager;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.service.notification.StatusBarNotification;
import android.util.Log;

/**
 * 后台媒体按钮申请焦点失败时，使用当前通知恢复 audio_service 的前台状态。
 * 放在插件包内以访问现有服务实例，避免启动第二个服务或创建重复的播放卡片。
 */
public final class PlaybackForegroundRecovery {
    private static final String TAG = "PlaybackForeground";

    private PlaybackForegroundRecovery() {}

    /**
     * 仅恢复 Android 15 及以上仍有媒体通知的播放服务。
     * 系统拒绝恢复时返回 false，交由调用方保持暂停并提示用户。
     */
    public static boolean restore() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            return false;
        }
        AudioService service = AudioService.instance;
        if (service == null) {
            return false;
        }

        String channel = new AudioServiceConfig(service).androidNotificationChannelId;
        NotificationManager manager = service.getSystemService(NotificationManager.class);
        if (channel == null || manager == null) {
            return false;
        }

        for (StatusBarNotification status : manager.getActiveNotifications()) {
            Notification notification = status.getNotification();
            if (status.getTag() != null || !channel.equals(notification.getChannelId())) {
                continue;
            }
            try {
                service.startForeground(status.getId(), notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
                return true;
            } catch (IllegalStateException | SecurityException error) {
                Log.w(TAG, "系统拒绝恢复播放前台服务", error);
                return false;
            }
        }
        return false;
    }
}
