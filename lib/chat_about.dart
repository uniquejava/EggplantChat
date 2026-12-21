import 'package:flutter/services.dart' show appBuildName, appBuildNumber;
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:url_launcher/link.dart';

Future<void> showChatAbout(BuildContext context) => showShadDialog<void>(
  context: context,
  builder: (context) {
    final theme = ShadTheme.of(context);
    return ShadDialog(
      title: const Text('关于 EggplantChat'),
      constraints: const BoxConstraints(maxWidth: 400),
      actions: [
        ShadButton.outline(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_128.png',
            width: 64,
            height: 64,
            excludeFromSemantics: true,
          ),
          Text('EggplantChat', style: theme.textTheme.h4),
          if (appBuildName case final version?)
            Text(
              appBuildNumber == null
                  ? '版本 $version'
                  : '版本 $version（构建 $appBuildNumber）',
              style: theme.textTheme.muted,
            ),
          const SizedBox(height: 12),
          Link(
            uri: Uri.https('github.com', '/uniquejava'),
            builder: (_, open) => ShadButton.link(
              onPressed: open,
              child: const Text('作者 · uniquejava'),
            ),
          ),
          Link(
            uri: Uri.https('github.com', '/uniquejava/EggplantChat'),
            builder: (_, open) => ShadButton.link(
              onPressed: open,
              expands: true,
              child: const Text(
                'github.com/uniquejava/EggplantChat',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('© 2026 uniquejava', style: theme.textTheme.muted),
        ],
      ),
    );
  },
);
