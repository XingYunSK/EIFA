import 'package:flutter/material.dart';

import 'package:provider/provider.dart';

import 'package:omi/pages/settings/widgets/ignored_voices_sheet.dart';
import 'package:omi/providers/speaker_tag_prompts_provider.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// Voice recognition and learning preferences.
class VoiceProfileSettingsSection extends StatefulWidget {
  const VoiceProfileSettingsSection({super.key});

  @override
  State<VoiceProfileSettingsSection> createState() => _VoiceProfileSettingsSectionState();
}

class _VoiceProfileSettingsSectionState extends State<VoiceProfileSettingsSection> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<SpeakerTagPromptsProvider>().loadSettings();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SpeakerTagPromptsProvider>(
      builder: (context, provider, _) {
        final enabled = provider.settingsLoaded;
        return OmiSettingsGroup(
          header: context.l10n.voiceRecognitionSettings,
          children: [
            if (provider.useVoiceprintToIdentifyMe case final value?)
              OmiSettingsRow.toggle(
                key: const Key('voice_settings_identify_me_switch'),
                title: context.l10n.voiceSettingsIdentifyMe,
                value: value,
                onChanged: provider.canChangeOwnerVoiceSetting
                    ? (enabled) async {
                        final saved = await provider.setUseVoiceprintToIdentifyMe(enabled);
                        if (!saved && context.mounted) {
                          OmiFeedback.error(context, context.l10n.failedToSaveCheckConnection);
                        }
                      }
                    : null,
              ),
            OmiSettingsRow.toggle(
              key: const Key('voice_settings_ask_to_tag_switch'),
              title: context.l10n.voiceSettingsAskToTag,
              subtitle: context.l10n.voiceSettingsAskToTagSubtitle,
              value: provider.speakerTagPromptsEnabled,
              onChanged: enabled ? (value) => provider.setSpeakerTagPromptsEnabled(value) : null,
            ),
            OmiSettingsRow.toggle(
              key: const Key('voice_settings_save_others_switch'),
              title: context.l10n.speakerTagPromptSaveVoicesTitle,
              subtitle: context.l10n.voiceSettingsSaveOthersSubtitle,
              value: provider.saveOtherVoiceProfiles,
              onChanged: enabled ? (value) => provider.setSaveOtherVoiceProfiles(value, fromFirstPrompt: false) : null,
            ),
            OmiSettingsRow(
              key: const Key('voice_settings_ignored_voices'),
              title: context.l10n.ignoredVoicesTitle,
              subtitle: context.l10n.ignoredVoicesSubtitle,
              onTap: () => showIgnoredVoicesSheet(context),
            ),
          ],
        );
      },
    );
  }
}
