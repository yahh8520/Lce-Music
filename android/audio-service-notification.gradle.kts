import org.gradle.api.tasks.compile.JavaCompile

project(":audio_service") {
    val sourcePath = "com/ryanheise/audioservice/AudioService.java"
    val upstreamSource = layout.projectDirectory.file("src/main/java/$sourcePath")
    val generatedSource = layout.buildDirectory.file("generated/notification/$sourcePath")
    val patchScript = rootProject.layout.projectDirectory.file("audio-service-notification.gradle.kts")

    val patchAudioService = tasks.register("patchNotificationActions") {
        inputs.files(upstreamSource, patchScript)
        outputs.file(generatedSource)

        doLast {
            val original = upstreamSource.asFile.readText()

            fun String.replaceRequired(before: String, after: String): String {
                check(indexOf(before) >= 0 && indexOf(before) == lastIndexOf(before)) {
                    "audio_service 的 AudioService.java 已变更，请核对媒体通知动作补丁。"
                }
                return replace(before, after)
            }

            // MediaSession 和旧版 MediaStyle 各自读取动作，二者都保留同一套自定义操作。
            val patched = original.replaceRequired(
                "                customActions.add(customAction);",
                """
                |                customActions.add(customAction);
                |                if (control.customAction != null) {
                |                    nativeActions.add(createNotificationCustomAction(customAction));
                |                }
                """.trimMargin(),
            ).replaceRequired(
                """
                |        if (Build.VERSION.SDK_INT < 33) {
                |            style.setShowActionsInCompactView(compactActionIndices);
                |        }
                """.trimMargin(),
                "        style.setShowActionsInCompactView(compactActionIndices);",
            ).replaceRequired(
                "    PendingIntent buildMediaButtonPendingIntent(long action) {",
                """
                |    private static final String NOTIFICATION_PLAY_ACTION =
                |            "com.hoilai.mm.music.action.NOTIFICATION_PLAY";
                |
                |    /** 为启动卡片和正式播放卡片生成同一种自定义操作。 */
                |    NotificationCompat.Action createNotificationCustomAction(
                |            PlaybackStateCompat.CustomAction action) {
                |        Bundle extras = action.getExtras();
                |        Intent intent = new Intent(this, NotificationActionReceiver.class)
                |                .setAction(action.getAction())
                |                .putExtra("extras", extras);
                |        // 不同歌曲的收藏 PendingIntent 独立，旧卡片不会收到新歌的参数。
                |        if (extras != null && extras.getString("mediaId") != null) {
                |            intent.setData(Uri.fromParts("lce-media", extras.getString("mediaId"), null));
                |        }
                |        PendingIntent pendingIntent = PendingIntent.getBroadcast(this, 0, intent,
                |                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
                |        return new NotificationCompat.Action(action.getIcon(), action.getName(), pendingIntent);
                |    }
                |
                |    /** 通知按钮通过私有接收器转发给现有的 MediaSession 回调。 */
                |    public static final class NotificationActionReceiver extends android.content.BroadcastReceiver {
                |        @Override
                |        public void onReceive(Context context, Intent intent) {
                |            AudioService service = AudioService.instance;
                |            String action = intent.getAction();
                |            if (service != null && action != null) {
                |                if (NOTIFICATION_PLAY_ACTION.equals(action)) {
                |                    service.mediaSessionCallback.onPlay();
                |                } else {
                |                    service.mediaSessionCallback.onCustomAction(action, intent.getBundleExtra("extras"));
                |                }
                |            }
                |        }
                |    }
                |
                |    PendingIntent buildMediaButtonPendingIntent(long action) {
                |        // 部分设备的媒体会话收不到用作播放代用键的 KEYCODE_MUTE。
                |        if (action == PlaybackStateCompat.ACTION_PLAY) {
                |            Intent intent = new Intent(this, NotificationActionReceiver.class)
                |                    .setAction(NOTIFICATION_PLAY_ACTION);
                |            return PendingIntent.getBroadcast(this, 0, intent, PendingIntent.FLAG_IMMUTABLE);
                |        }
                """.trimMargin(),
            )

            generatedSource.get().asFile.apply {
                parentFile.mkdirs()
                writeText(patched)
            }
        }
    }

    // AGP 完成源码配置后再替换这一份 Java 文件，不修改 Flutter Pub 缓存。
    gradle.projectsEvaluated {
        tasks.withType<JavaCompile>().configureEach {
            val originalSources = source
            if (!originalSources.contains(upstreamSource.asFile)) return@configureEach
            dependsOn(patchAudioService)
            setSource(originalSources.filter { it != upstreamSource.asFile } + files(generatedSource))
        }
    }
}
