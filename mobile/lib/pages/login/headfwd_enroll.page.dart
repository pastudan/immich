import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/models/headfwd/headfwd_enroll_payload.model.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/websocket.provider.dart';
import 'package:immich_mobile/repositories/local_files_manager.repository.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/headfwd_enroll.service.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

@RoutePage()
class HeadfwdEnrollPage extends HookConsumerWidget {
  const HeadfwdEnrollPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stage = useState<HeadfwdEnrollStage?>(null);
    final isProcessing = useState(false);
    final payload = useState<HeadfwdEnrollPayload?>(null);
    final scannerController = useMemoized(
      () => MobileScannerController(
        facing: CameraFacing.back,
        detectionSpeed: DetectionSpeed.noDuplicates,
      ),
    );

    useEffect(() {
      return scannerController.dispose;
    }, [scannerController]);

    Future<void> handleSyncFlow() async {
      final backgroundManager = ref.read(backgroundSyncProvider);

      await backgroundManager.syncLocal(full: true);
      await backgroundManager.syncRemote();
      await backgroundManager.hashAssets();

      if (Store.get(StoreKey.syncAlbums, false)) {
        await backgroundManager.syncLinkedAlbum();
      }
    }

    Future<void> getManageMediaPermission() async {
      final hasPermission = await ref.read(localFilesManagerRepositoryProvider).hasManageMediaPermission();
      if (!hasPermission) {
        await showDialog(
          context: context,
          builder: (BuildContext context) {
            return AlertDialog(
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
              elevation: 5,
              title: Text(
                'manage_media_access_title',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: context.primaryColor),
              ).tr(),
              content: SingleChildScrollView(
                child: ListBody(
                  children: [
                    const Text('manage_media_access_subtitle', style: TextStyle(fontSize: 14)).tr(),
                    const SizedBox(height: 4),
                    const Text('manage_media_access_rationale', style: TextStyle(fontSize: 12)).tr(),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    'cancel'.tr(),
                    style: TextStyle(fontWeight: FontWeight.w600, color: context.primaryColor),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    ref.read(localFilesManagerRepositoryProvider).requestManageMediaPermission();
                    Navigator.of(context).pop();
                  },
                  child: Text(
                    'manage_media_access_settings'.tr(),
                    style: TextStyle(fontWeight: FontWeight.w600, color: context.primaryColor),
                  ),
                ),
              ],
            );
          },
        );
      }
    }

    bool isSyncRemoteDeletionsMode() => Platform.isAndroid && Store.get(StoreKey.manageLocalMediaAndroid, false);

    Future<void> finalizeLogin() async {
      final permission = ref.watch(galleryPermissionNotifier);
      final isBeta = Store.isBetaTimelineEnabled;

      if (!isBeta && (permission.isGranted || permission.isLimited)) {
        unawaited(ref.watch(backupProvider.notifier).resumeBackup());
      }

      if (isBeta) {
        await ref.read(galleryPermissionNotifier.notifier).requestGalleryPermission();
        if (isSyncRemoteDeletionsMode()) {
          await getManageMediaPermission();
        }
        unawaited(handleSyncFlow());
        ref.read(websocketProvider.notifier).connect();
        unawaited(context.replaceRoute(const TabShellRoute()));
        return;
      }

      ref.read(websocketProvider.notifier).connect();
      unawaited(context.replaceRoute(const TabControllerRoute()));
    }

    Future<void> showBlockingError(String message) async {
      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Scan QR'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      if (context.mounted) {
        context.popRoute();
      }
    }

    Future<bool> showRetryError(String message) async {
      final result = await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Enrollment failed'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Back'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
      return result == true;
    }

    Future<void> startEnrollment(HeadfwdEnrollPayload enrollPayload) async {
      if (isProcessing.value) {
        return;
      }
      isProcessing.value = true;
      stage.value = HeadfwdEnrollStage.startingTailscale;

      bool retry = false;
      try {
        final service = ref.read(headfwdEnrollServiceProvider);
        final result = await service.enroll(
          enrollPayload,
          onStage: (nextStage) => stage.value = nextStage,
        );

        stage.value = HeadfwdEnrollStage.savingSession;
        final success = await ref.read(authProvider.notifier).saveAuthInfo(accessToken: result.accessToken);
        if (!success) {
          throw const HeadfwdEnrollException('Failed to save session.');
        }

        await finalizeLogin();
      } on FormatException catch (error) {
        await showBlockingError(error.message);
      } on HeadfwdEnrollException catch (error) {
        retry = await showRetryError(error.message);
      } catch (error) {
        retry = await showRetryError('Enrollment failed. Please try again.');
      } finally {
        isProcessing.value = false;
      }

      if (retry && payload.value != null) {
        await startEnrollment(payload.value!);
      } else if (!retry && context.mounted) {
        context.popRoute();
      }
    }

    Future<void> onDetect(BarcodeCapture capture) async {
      if (isProcessing.value) {
        return;
      }

      if (capture.barcodes.isEmpty) {
        return;
      }

      final barcode = capture.barcodes.firstWhere(
        (barcode) => barcode.rawValue != null && barcode.rawValue!.isNotEmpty,
        orElse: () => capture.barcodes.first,
      );
      final raw = barcode.rawValue;
      if (raw == null || raw.isEmpty) {
        return;
      }

      try {
        await scannerController.stop();
        final enrollPayload = HeadfwdEnrollPayload.parse(raw);
        payload.value = enrollPayload;
        await startEnrollment(enrollPayload);
      } on FormatException catch (error) {
        await showBlockingError(error.message);
      } catch (_) {
        await showBlockingError('Invalid QR code.');
      }
    }

    String stageLabel(HeadfwdEnrollStage? currentStage) {
      switch (currentStage) {
        case HeadfwdEnrollStage.startingTailscale:
          return 'Starting secure connection...';
        case HeadfwdEnrollStage.waitingForTailscale:
          return 'Waiting for secure network...';
        case HeadfwdEnrollStage.settingUpServer:
          return 'Connecting to Immich...';
        case HeadfwdEnrollStage.claiming:
          return 'Claiming session...';
        case HeadfwdEnrollStage.savingSession:
          return 'Saving session...';
        default:
          return 'Scan the enrollment QR code';
      }
    }

    if (!Platform.isIOS) {
      return Scaffold(
        appBar: AppBar(title: const Text('Scan QR')),
        body: const Center(child: Text('QR enrollment is only available on iOS.')),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Scan QR')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(ImmichSpacing.md),
          child: Column(
            children: [
              Text(
                stageLabel(stage.value),
                style: context.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: ImmichSpacing.md),
              if (stage.value == null)
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: MobileScanner(
                      controller: scannerController,
                      onDetect: onDetect,
                    ),
                  ),
                )
              else
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: ImmichSpacing.md),
                        Text(
                          stageLabel(stage.value),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: ImmichSpacing.md),
                        if (payload.value != null)
                          Text(
                            payload.value!.immichBaseUrl,
                            style: context.textTheme.bodySmall,
                            textAlign: TextAlign.center,
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: ImmichSpacing.md),
              if (stage.value == null)
                ImmichTextButton(
                  labelText: 'back'.t(context: context),
                  icon: Icons.arrow_back,
                  variant: ImmichVariant.ghost,
                  onPressed: () => context.popRoute(),
                )
              else
                ImmichTextButton(
                  labelText: 'cancel'.t(context: context),
                  icon: Icons.close,
                  variant: ImmichVariant.ghost,
                  onPressed: () async {
                    await scannerController.stop();
                    if (context.mounted) {
                      context.popRoute();
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
