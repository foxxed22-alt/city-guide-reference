import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

typedef RouteShareInvoker = Future<ShareResult> Function(ShareParams params);
typedef RouteShareErrorCallback =
    void Function(Object error, StackTrace stackTrace);

/// A small, model-independent share action for a route card.
///
/// Only [title] and [district] are sent to the platform share sheet. [routeId]
/// stays local and can be used by the host for logging or testing. Hints,
/// tokens and account data are intentionally not accepted by this API.
class RouteShareButton extends StatefulWidget {
  const RouteShareButton({
    super.key,
    required this.routeId,
    required this.title,
    required this.district,
    this.enabled = true,
    this.shareInvoker,
    this.onResult,
    this.onError,
  });

  final String routeId;
  final String title;
  final String district;
  final bool enabled;

  /// Injectable for widget tests. In production [SharePlus.instance.share] is
  /// used.
  final RouteShareInvoker? shareInvoker;
  final ValueChanged<ShareResult>? onResult;
  final RouteShareErrorCallback? onError;

  @override
  State<RouteShareButton> createState() => _RouteShareButtonState();
}

class _RouteShareButtonState extends State<RouteShareButton> {
  bool _sharing = false;
  String? _errorMessage;

  Future<void> _share() async {
    if (_sharing || !widget.enabled) return;

    Rect? sharePositionOrigin;
    final renderObject = context.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      sharePositionOrigin =
          renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }

    final invoker = widget.shareInvoker ?? SharePlus.instance.share;
    setState(() {
      _sharing = true;
      _errorMessage = null;
    });

    try {
      final result = await invoker(
        ShareParams(
          text: '${widget.title}\n${widget.district}',
          title: 'Поделиться маршрутом',
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
      if (!context.mounted) return;
      widget.onResult?.call(result);
    } catch (error, stackTrace) {
      if (!context.mounted) return;
      setState(() {
        _errorMessage =
            'Не удалось открыть системное меню. Попробуйте ещё раз.';
      });
      widget.onError?.call(error, stackTrace);
    } finally {
      if (context.mounted) {
        setState(() => _sharing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final errorMessage = _errorMessage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton(
          onPressed: widget.enabled && !_sharing ? _share : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Flexible(child: Text('Поделиться маршрутом')),
              if (_sharing) ...[
                const SizedBox(width: 10),
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ],
          ),
        ),
        if (errorMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                errorMessage,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
      ],
    );
  }
}
