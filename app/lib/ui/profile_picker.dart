// Profile picker for Hermes gadget profile switching.
//
// A modal grid of the profiles the gateway offers this device
// (GadgetService.profiles): each tile shows the profile's thumbnail
// (face.thumb stream, converted to PNG by the service) or a fallback
// tile — the profile's initial on Hermes theme colours — plus its
// display name. The current profile is badged; tapping another tile
// asks the gateway to switch (GadgetService.selectProfile) and the
// sheet closes: the confirmation arrives as a `profile` message and
// the chat/companion screens update from GadgetService.onProfileState
// without losing the conversation or the pairing.

import 'package:flutter/material.dart';

import '../src/gadget/service.dart';
import 'hermes_theme.dart';

/// Shows the profile picker as a modal bottom sheet.
Future<void> showProfilePicker(BuildContext context, GadgetService service) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => ProfilePickerSheet(service: service),
  );
}

class ProfilePickerSheet extends StatelessWidget {
  const ProfilePickerSheet({super.key, required this.service});

  final GadgetService service;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<void>(
      stream: service.onProfileState,
      builder: (context, _) {
        final profiles = service.profiles;
        final current = service.currentProfile;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Switch Hermes profile',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (service.lastProfileError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Last switch refused: ${service.lastProfileError}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                if (profiles.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'No switchable profiles offered by the gateway yet.',
                    ),
                  )
                else
                  Flexible(
                    child: GridView.builder(
                      shrinkWrap: true,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.82,
                          ),
                      itemCount: profiles.length,
                      itemBuilder: (context, i) {
                        final entry = profiles[i];
                        final thumb = service.profileThumbs[entry.id];
                        final isCurrent = entry.id == current;
                        return InkWell(
                          key: ValueKey('profile_tile_${entry.id}'),
                          onTap: () {
                            service.selectProfile(entry.id);
                            Navigator.of(context).pop();
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Stack(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: thumb != null
                                        ? Image.memory(
                                            thumb.pngBytes,
                                            width: 72,
                                            height: 72,
                                            fit: BoxFit.cover,
                                          )
                                        : _FallbackFace(name: entry.name),
                                  ),
                                  if (isCurrent)
                                    const Positioned(
                                      right: 2,
                                      top: 2,
                                      child: CircleAvatar(
                                        radius: 10,
                                        backgroundColor: hermesGold,
                                        child: Icon(
                                          Icons.check,
                                          size: 13,
                                          color: hermesInk,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                entry.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: isCurrent
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Fallback tile when a profile has no face/thumbnail: its initial
/// letter on the Hermes indigo/gold theme.
class _FallbackFace extends StatelessWidget {
  const _FallbackFace({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final initial = name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();
    return Container(
      width: 72,
      height: 72,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [hermesIndigo, hermesIndigoDeep],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: const TextStyle(
            color: hermesGold,
            fontSize: 30,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
