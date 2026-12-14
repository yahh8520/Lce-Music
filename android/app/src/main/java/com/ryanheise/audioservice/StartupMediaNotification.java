package com.ryanheise.audioservice;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Intent;
import android.os.Bundle;
import android.service.notification.StatusBarNotification;
import android.support.v4.media.session.MediaControllerCompat;
import android.support.v4.media.session.MediaSessionCompat;
import android.support.v4.media.session.PlaybackStateCompat;

import androidx.core.app.NotificationCompat;
import androidx.media.app.NotificationCompat.MediaStyle;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * 在播放前发布已有媒体会话的通知，随后由 audio_service 接管同一张卡片。
 */
public final class StartupMediaNotification {
    // audio_service 0.18.19 的播放通知 ID。复用后，播放服务可原地替换或取消卡片。
    private static final int PLAYBACK_NOTIFICATION_ID = 1124;
    private static final int OPEN_APP_REQUEST_CODE = 1125;

    private StartupMediaNotification() {}

    /**
     * 发布普通媒体通知。准备媒体会话使用 prepare，用户选择播放后才启动音频。
     */
    public static void show(String title, String artist, boolean canPlay,
                            List<Map<String, String>> customActions) {
        AudioService service = AudioService.instance;
        if (service == null || service.isPlaying()) {
            return;
        }
        AudioServiceConfig config = service.getConfig();
        NotificationManager manager = service.getSystemService(NotificationManager.class);
        MediaSessionCompat.Token token = service.getSessionToken();
        String channelId = config.androidNotificationChannelId;
        if (manager == null || token == null || channelId == null) {
            return;
        }

        boolean hasStartupNotification = false;
        for (StatusBarNotification active : manager.getActiveNotifications()) {
            if (active.getTag() != null || active.getId() != PLAYBACK_NOTIFICATION_ID) {
                continue;
            }
            // 正式播放卡片已经发布时，延迟到达的启动更新不能覆盖它。
            if ((active.getNotification().flags & Notification.FLAG_FOREGROUND_SERVICE) != 0) {
                return;
            }
            hasStartupNotification = true;
        }

        // 渠道首次使用可发生在启播前，保留原播放通知的名称和低提醒级别。
        if (manager.getNotificationChannel(channelId) == null) {
            NotificationChannel channel = new NotificationChannel(
                    channelId, config.androidNotificationChannelName, NotificationManager.IMPORTANCE_LOW);
            channel.setShowBadge(config.androidShowNotificationBadge);
            channel.setDescription(config.androidNotificationChannelDescription);
            manager.createNotificationChannel(channel);
        }
        MediaStyle style = new MediaStyle().setMediaSession(token);
        NotificationCompat.Builder notification = new NotificationCompat.Builder(service, channelId)
                .setContentTitle(title)
                .setContentText(artist)
                .setSmallIcon(service.getResourceId(config.androidNotificationIcon))
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setDeleteIntent(service.buildDeletePendingIntent())
                .setStyle(style);
        Intent openApp = service.getPackageManager().getLaunchIntentForPackage(service.getPackageName());
        if (openApp != null) {
            notification.setContentIntent(PendingIntent.getActivity(service, OPEN_APP_REQUEST_CODE,
                    openApp, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
        }
        List<NotificationCompat.Action> actions = new ArrayList<>();
        if (canPlay) {
            actions.add(service.createAction("drawable/audio_service_skip_previous",
                    "上一首", PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS));
            actions.add(service.createAction("drawable/audio_service_play_arrow",
                    "播放", PlaybackStateCompat.ACTION_PLAY));
            actions.add(service.createAction("drawable/audio_service_skip_next",
                    "下一首", PlaybackStateCompat.ACTION_SKIP_TO_NEXT));
        }
        int firstTransport = 0;
        for (Map<String, String> action : customActions) {
            String name = action.get("name");
            String label = action.get("label");
            String icon = action.get("icon");
            if (name == null || label == null || icon == null) {
                continue;
            }
            int iconId = service.getResourceId(icon);
            if (iconId == 0) {
                continue;
            }
            PlaybackStateCompat.CustomAction.Builder customAction =
                    new PlaybackStateCompat.CustomAction.Builder(name, label, iconId);
            String mediaId = action.get("mediaId");
            if (mediaId != null) {
                Bundle extras = new Bundle();
                extras.putString("mediaId", mediaId);
                customAction.setExtras(extras);
            }
            NotificationCompat.Action button = service.createNotificationCustomAction(customAction.build());
            // 与播放中的卡片一致，只有实际插入的收藏按钮才占用左侧位置。
            if ("toggleFavorite".equals(name)) {
                actions.add(0, button);
                firstTransport++;
            } else {
                actions.add(button);
            }
        }
        for (NotificationCompat.Action action : actions) {
            notification.addAction(action);
        }
        if (canPlay) {
            style.setShowActionsInCompactView(firstTransport, firstTransport + 1, firstTransport + 2);
        }
        if (!hasStartupNotification) {
            new MediaControllerCompat(service, token).getTransportControls().prepare();
        }
        manager.notify(PLAYBACK_NOTIFICATION_ID, notification.build());
    }
}
