import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_code_editor/flutter_code_editor.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_highlight/themes/monokai-sublime.dart';
import 'package:highlight/highlight.dart' show Mode;
import 'package:highlight/languages/css.dart' as lang_css;
import 'package:highlight/languages/dart.dart' as lang_dart;
import 'package:highlight/languages/go.dart' as lang_go;
import 'package:highlight/languages/java.dart' as lang_java;
import 'package:highlight/languages/javascript.dart' as lang_js;
import 'package:highlight/languages/json.dart' as lang_json;
import 'package:highlight/languages/kotlin.dart' as lang_kotlin;
import 'package:highlight/languages/php.dart' as lang_php;
import 'package:highlight/languages/python.dart' as lang_python;
import 'package:highlight/languages/rust.dart' as lang_rust;
import 'package:highlight/languages/shell.dart' as lang_shell;
import 'package:highlight/languages/sql.dart' as lang_sql;
import 'package:highlight/languages/swift.dart' as lang_swift;
import 'package:highlight/languages/typescript.dart' as lang_ts;
import 'package:highlight/languages/xml.dart' as lang_xml;
import 'package:highlight/languages/yaml.dart' as lang_yaml;
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/models.dart';
import '../../core/theme_controller.dart';
import '../widgets/numi_loading_animation.dart';

/// Returned to CoderChatScreen when the editor closes.
class CoderEditorResult {
  const CoderEditorResult({
    required this.file,
    this.requestCoderReview = false,
  });

  final FileItem file;
  final bool requestCoderReview;
}

class CoderEditorScreen extends ConsumerStatefulWidget {
  const CoderEditorScreen({
    super.key,
    required this.projectId,
    required this.projectName,
    required this.file,
    this.onFileChanged,
    this.embedded = false,
    this.onPreviewRequested,
    this.onDiffRequested,
    this.onTerminalRequested,
    this.showWorkspaceTabs = false,
    this.mobileIntegrated = false,
    this.openFiles = const [],
    this.onSelectOpenFile,
    this.onCloseOpenFile,
    this.onBackToChat,
    this.onOpenFiles,
    this.onMobilePreviewRequested,
    this.onAskCoder,
    this.onAttachFile,
    this.latestCoderMessage,
    this.coderIsWorking = false,
    this.attachmentCount = 0,
  });

  final String projectId;
  final String projectName;
  final FileItem file;
  final ValueChanged<FileItem>? onFileChanged;
  final bool embedded;
  final Future<void> Function()? onPreviewRequested;
  final Future<void> Function()? onDiffRequested;
  final Future<void> Function()? onTerminalRequested;
  final bool showWorkspaceTabs;
  final bool mobileIntegrated;
  final List<FileItem> openFiles;
  final ValueChanged<FileItem>? onSelectOpenFile;
  final ValueChanged<FileItem>? onCloseOpenFile;
  final VoidCallback? onBackToChat;
  final VoidCallback? onOpenFiles;
  final Future<void> Function()? onMobilePreviewRequested;
  final Future<void> Function(String prompt)? onAskCoder;
  final Future<void> Function()? onAttachFile;
  final String? latestCoderMessage;
  final bool coderIsWorking;
  final int attachmentCount;

  @override
  ConsumerState<CoderEditorScreen> createState() => _CoderEditorScreenState();
}

class _CoderEditorScreenState extends ConsumerState<CoderEditorScreen> {
  int _embeddedTab = 0;
  late final CodeController _controller;
  late final UndoHistoryController _undoController;
  late final FocusNode _editorFocusNode;
  late final TextEditingController _coderPromptController;

  late String _savedContent;
  bool _dirty = false;
  bool _saving = false;
  bool _allowPop = false;
  bool _applyingLocalFix = false;
  bool _fixWasApplied = false;
  bool _editingMode = true;
  String? _lastDiffBefore;
  String? _lastDiffAfter;
  Timer? _autoSaveTimer;
  String? _statusMessage;

  String get _extension {
    final name = widget.file.path.toLowerCase();
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1);
  }

  bool get _isPython => _extension == 'py' || _extension == 'pyw';
  int get _lineCount => '\n'.allMatches(_controller.text).length + 1;
  int get _characterCount => _controller.text.length;

  @override
  void initState() {
    super.initState();
    _savedContent = widget.file.content;
    _undoController = UndoHistoryController();
    _undoController.addListener(_refreshUndoState);
    _editorFocusNode = FocusNode();
    _coderPromptController = TextEditingController();
    _controller = CodeController(
      text: widget.file.content,
      language: _languageForPath(widget.file.path),
    );
    _controller.addListener(_handleCodeChanged);
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _controller.removeListener(_handleCodeChanged);
    _controller.dispose();
    _undoController.removeListener(_refreshUndoState);
    _undoController.dispose();
    _editorFocusNode.dispose();
    _coderPromptController.dispose();
    super.dispose();
  }

  void _refreshUndoState() {
    if (mounted) setState(() {});
  }

  Mode? _languageForPath(String path) {
    final name = path.toLowerCase();
    final ext = name.contains('.') ? name.split('.').last : '';
    return switch (ext) {
      'dart' => lang_dart.dart,
      'py' || 'pyw' => lang_python.python,
      'js' || 'jsx' || 'mjs' || 'cjs' => lang_js.javascript,
      'ts' || 'tsx' => lang_ts.typescript,
      'json' => lang_json.json,
      'yaml' || 'yml' => lang_yaml.yaml,
      'html' || 'htm' => lang_xml.xml,
      'xml' || 'svg' => lang_xml.xml,
      'css' || 'scss' => lang_css.css,
      'sql' => lang_sql.sql,
      'java' => lang_java.java,
      'kt' || 'kts' => lang_kotlin.kotlin,
      'go' => lang_go.go,
      'rs' => lang_rust.rust,
      'sh' || 'bash' => lang_shell.shell,
      'swift' => lang_swift.swift,
      'php' => lang_php.php,
      _ => null,
    };
  }

  String get _languageLabel => switch (_extension) {
    'dart' => 'Dart',
    'py' || 'pyw' => 'Python',
    'js' || 'jsx' || 'mjs' || 'cjs' => 'JavaScript',
    'ts' || 'tsx' => 'TypeScript',
    'json' => 'JSON',
    'yaml' || 'yml' => 'YAML',
    'html' || 'htm' => 'HTML',
    'xml' || 'svg' => 'XML',
    'css' || 'scss' => 'CSS',
    'sql' => 'SQL',
    'java' => 'Java',
    'kt' || 'kts' => 'Kotlin',
    'go' => 'Go',
    'rs' => 'Rust',
    'sh' || 'bash' => 'Shell',
    'swift' => 'Swift',
    'php' => 'PHP',
    _ => 'Texto plano',
  };

  bool _isPythonCodePosition(String source, int targetOffset) {
    String? quote;
    var escaped = false;
    var inComment = false;
    var index = 0;

    while (index < targetOffset && index < source.length) {
      final char = source[index];
      if (inComment) {
        if (char == '\n') inComment = false;
        index++;
        continue;
      }
      if (quote != null) {
        if (escaped) {
          escaped = false;
          index++;
          continue;
        }
        if (char == '\\') {
          escaped = true;
          index++;
          continue;
        }
        if (source.startsWith(quote, index)) {
          index += quote.length;
          quote = null;
          continue;
        }
        index++;
        continue;
      }
      if (char == '#') {
        inComment = true;
        index++;
        continue;
      }
      if (char == '\'' || char == '"') {
        final triple = '$char$char$char';
        quote = source.startsWith(triple, index) ? triple : char;
        index += quote.length;
        continue;
      }
      index++;
    }
    return quote == null && !inComment;
  }

  void _handleCodeChanged() {
    if (_applyingLocalFix) return;

    // A safe, targeted Python typo fix. It triggers only when the user types
    // the opening parenthesis immediately after `pint`, not on every AI call.
    if (_isPython) {
      final text = _controller.text;
      final match = RegExp(r'\bpint(?=\()').firstMatch(text);
      final cursor = _controller.selection.baseOffset;
      if (match != null &&
          _isPythonCodePosition(text, match.start) &&
          match.end < text.length &&
          text[match.end] == '(' &&
          cursor == match.end + 1) {
        final corrected = text.replaceRange(match.start, match.end, 'print');
        _lastDiffBefore = 'pint';
        _lastDiffAfter = 'print';
        _applyingLocalFix = true;
        _controller.value = _controller.value.copyWith(
          text: corrected,
          selection: TextSelection.collapsed(offset: cursor + 1),
          composing: TextRange.empty,
        );
        _applyingLocalFix = false;
        _fixWasApplied = true;
        _statusMessage = 'Corrección instantánea: pint → print';
      }
    }

    if (!mounted) return;
    setState(() {
      _dirty = _controller.text != _savedContent;
    });
    widget.onFileChanged?.call(_fileWithContent(_controller.text));
    _autoSaveTimer?.cancel();
    if (_dirty) {
      _autoSaveTimer = Timer(const Duration(milliseconds: 850), () {
        if (mounted && _dirty) unawaited(_save(silent: true));
      });
    }
  }

  FileItem _fileWithContent(String content) => FileItem(
    id: widget.file.id,
    projectId: widget.file.projectId,
    name: widget.file.name,
    path: widget.file.path,
    isDirectory: widget.file.isDirectory,
    content: content,
    parentId: widget.file.parentId,
  );

  Future<bool> _save({bool silent = false}) async {
    if (_saving) return false;
    final content = _controller.text;
    if (content == _savedContent) {
      if (!silent && mounted) {
        setState(() => _statusMessage = 'Todos los cambios están guardados.');
      }
      return true;
    }

    setState(() {
      _saving = true;
      _statusMessage = 'Guardando en el proyecto…';
    });

    var saveSucceeded = false;
    try {
      final response = await ApiClient.put(
        '/projects/${Uri.encodeComponent(widget.projectId)}/files/${Uri.encodeComponent(widget.file.id)}',
        {'content': content},
      );
      ApiClient.decode(response);
      if (!mounted) return false;
      saveSucceeded = true;
      setState(() {
        _savedContent = content;
        _dirty = _controller.text != content;
        _statusMessage = _dirty
            ? 'Guardado; hay cambios más recientes pendientes'
            : 'Guardado en el proyecto';
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      setState(
        () => _statusMessage = silent
            ? 'Autoguardado pendiente; se conservaron tus cambios'
            : 'No se pudo guardar. Revisa la conexión e inténtalo de nuevo.',
      );
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ApiException
                  ? error.message
                  : 'No se pudo guardar el archivo.',
            ),
          ),
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        if (saveSucceeded && _dirty) {
          _autoSaveTimer?.cancel();
          _autoSaveTimer = Timer(const Duration(milliseconds: 850), () {
            if (mounted && _dirty) unawaited(_save(silent: true));
          });
        }
      }
    }
  }

  Future<void> _saveAndStay() async {
    await _save();
  }

  Future<void> _askCoderToRepair() async {
    // Persist the exact buffer first so the server-side Coder and the editor
    // always operate on the same version of the file.
    if (_dirty && !await _save()) return;
    if (!mounted) return;
    setState(() => _allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    Navigator.of(context).pop(
      CoderEditorResult(
        file: _fileWithContent(_savedContent),
        requestCoderReview: true,
      ),
    );
  }

  Future<void> _exitEditor() async {
    if (_saving) return;

    if (_dirty) {
      final action = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Cambios sin guardar'),
          content: const Text(
            'Guarda el archivo antes de salir o descarta los cambios de esta sesión.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'stay'),
              child: const Text('Seguir editando'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'discard'),
              child: const Text('Descartar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'save'),
              child: const Text('Guardar y salir'),
            ),
          ],
        ),
      );
      if (!mounted || action == null || action == 'stay') return;
      if (action == 'save' && !await _save()) return;
    }

    if (!mounted) return;
    setState(() => _allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    Navigator.of(
      context,
    ).pop(CoderEditorResult(file: _fileWithContent(_savedContent)));
  }

  void _applyAvailableQuickFixes() {
    if (!_isPython) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Las correcciones rápidas locales están disponibles para Python. Usa “Corregir con Coder” para revisar otros lenguajes.',
          ),
        ),
      );
      return;
    }
    final source = _controller.text;
    final matches = RegExp(r'\bpint(?=\s*\()').allMatches(source).toList();
    var corrected = source;
    for (final match in matches.reversed) {
      if (_isPythonCodePosition(source, match.start)) {
        corrected = corrected.replaceRange(match.start, match.end, 'print');
      }
    }
    if (corrected == _controller.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se encontraron errores conocidos para corregir automáticamente.',
          ),
        ),
      );
      return;
    }
    _controller.value = _controller.value.copyWith(
      text: corrected,
      selection: TextSelection.collapsed(offset: corrected.length),
      composing: TextRange.empty,
    );
    _fixWasApplied = true;
    _lastDiffBefore = 'pint';
    _lastDiffAfter = 'print';
    setState(() {
      _dirty = _controller.text != _savedContent;
      _statusMessage = 'Corrección rápida aplicada: pint → print';
    });
    widget.onFileChanged?.call(_fileWithContent(_controller.text));
    _autoSaveTimer?.cancel();
    if (_dirty) {
      _autoSaveTimer = Timer(const Duration(milliseconds: 850), () {
        if (mounted && _dirty) unawaited(_save(silent: true));
      });
    }
  }

  void _copyCurrentFile() {
    Clipboard.setData(ClipboardData(text: _controller.text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Código copiado')));
  }

  void _submitCoderPrompt() {
    final prompt = _coderPromptController.text.trim();
    if (prompt.isEmpty || widget.onAskCoder == null) return;
    _coderPromptController.clear();
    setState(() {});
    unawaited(widget.onAskCoder!(prompt));
  }

  Future<void> _returnToChat() async {
    _autoSaveTimer?.cancel();
    if (_saving) return;
    if (_dirty && !await _save()) return;
    if (!mounted) return;
    widget.onBackToChat?.call();
  }

  Future<void> _openMobilePreview() async {
    _autoSaveTimer?.cancel();
    if (_saving) return;
    if (_dirty && !await _save()) return;
    if (!mounted) return;
    await widget.onMobilePreviewRequested?.call();
  }

  Widget _buildMobileOpenFileTabs(AppPalette palette) {
    final files = widget.openFiles.isEmpty ? [widget.file] : widget.openFiles;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              itemCount: files.length,
              separatorBuilder: (_, _) => const SizedBox(width: 5),
              itemBuilder: (context, index) {
                final file = files[index];
                final selected = file.id == widget.file.id;
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: selected
                      ? null
                      : () => widget.onSelectOpenFile?.call(file),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 180),
                    padding: const EdgeInsets.only(left: 10, right: 4),
                    decoration: BoxDecoration(
                      color: selected
                          ? const Color(0xFFF0F0F2)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected ? const Color(0xFFE5E5EA) : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          LucideIcons.fileCode2,
                          size: 14,
                          color: selected ? const Color(0xFF007AFF) : const Color(0xFF6E6E73),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: selected
                                  ? const Color(0xFF1D1D1F)
                                  : const Color(0xFF6E6E73),
                              fontSize: 11,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 3),
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => widget.onCloseOpenFile?.call(file),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              LucideIcons.x,
                              size: 12,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            tooltip: 'Abrir archivos del proyecto',
            onPressed: widget.onOpenFiles,
            visualDensity: VisualDensity.compact,
            icon: const Icon(LucideIcons.plus, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildCoderPromptComposer(AppPalette palette) {
    return Container(
      height: 72,
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE5E5EA))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Adjuntar o crear archivo',
            onPressed: widget.onAttachFile == null
                ? null
                : () => unawaited(widget.onAttachFile!()),
            color: const Color(0xFF6E6E73),
            icon: const Icon(LucideIcons.plus, size: 23),
          ),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 48, maxHeight: 56),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFF7F7F8),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: const Color(0xFFE5E5EA)),
              ),
              alignment: Alignment.center,
              child: TextField(
                controller: _coderPromptController,
                onChanged: (_) => setState(() {}),
                minLines: 1,
                maxLines: 2,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _submitCoderPrompt(),
                style: const TextStyle(
                  color: Color(0xFF1D1D1F),
                  fontSize: 13,
                  height: 1.25,
                ),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  hintText: widget.attachmentCount > 0
                      ? '${widget.attachmentCount} adjunto(s) · Pide un cambio…'
                      : 'Pide un cambio o crea un archivo…',
                  hintStyle: const TextStyle(
                    color: Color(0xFF8E8E93),
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 7),
          IconButton.filled(
            tooltip: 'Enviar a Numination IA',
            onPressed: widget.onAskCoder == null ||
                    _coderPromptController.text.trim().isEmpty
                ? null
                : _submitCoderPrompt,
            icon: const Icon(LucideIcons.arrowUp, size: 19),
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xFF1D1D1F),
              foregroundColor: Colors.white,
              minimumSize: const Size(38, 38),
              maximumSize: const Size(38, 38),
              padding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
    );
  }

  Widget _embeddedWorkspaceTab(
    AppPalette palette,
    String label,
    int index,
    IconData icon,
    Future<void> Function()? action,
  ) {
    final selected = _embeddedTab == index;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: TextButton.icon(
        onPressed: action == null && index != 0
            ? null
            : () async {
                setState(() => _embeddedTab = index);
                if (action != null) await action();
                if (mounted && index != 0) setState(() => _embeddedTab = 0);
              },
        icon: Icon(icon, size: 15),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: selected
              ? palette.textPrimary
              : palette.textSecondary,
          backgroundColor: selected ? palette.surfaceAlt : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 32),
          textStyle: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.mobileIntegrated || widget.showWorkspaceTabs
        ? AppPalette.of(AppThemeMode.light)
        : ref.watch(appPaletteProvider);
    final syntaxTheme = widget.mobileIntegrated ? githubTheme : (palette.isDark ? monokaiSublimeTheme : githubTheme);

    return PopScope<CoderEditorResult>(
      canPop: !widget.embedded && _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (widget.mobileIntegrated && !didPop) {
          unawaited(_returnToChat());
        } else if (!widget.embedded && !didPop) {
          _exitEditor();
        }
      },
      child: Scaffold(
        backgroundColor: palette.background,
        appBar: AppBar(
          toolbarHeight: widget.mobileIntegrated
              ? 54
              : widget.embedded
              ? 42
              : kToolbarHeight,
          elevation: 0,
          backgroundColor: widget.mobileIntegrated
              ? Colors.white
              : widget.embedded
              ? palette.surface
              : palette.background,
          surfaceTintColor: Colors.transparent,
          leading: widget.mobileIntegrated
              ? IconButton(
                  tooltip: 'Volver al chat',
                  onPressed: _returnToChat,
                  icon: const Icon(LucideIcons.arrowLeft),
                )
              : widget.embedded
              ? null
              : IconButton(
                  tooltip: 'Volver a Coder',
                  onPressed: _exitEditor,
                  icon: const Icon(LucideIcons.arrowLeft),
                ),
          titleSpacing: 0,
          title: widget.mobileIntegrated
              ? Row(
                  children: [
                    const Icon(LucideIcons.menu, size: 18, color: Color(0xFF6E6E73)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.file.path.contains('/')
                                  ? widget.file.path.split('/').first
                                  : 'src',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFF6E6E73), fontSize: 10),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 5),
                            child: Icon(LucideIcons.chevronRight, size: 11, color: Color(0xFF9A9AA0)),
                          ),
                          Flexible(
                            child: Text(
                              widget.file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFF1D1D1F), fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : widget.embedded
              ? Row(
                  children: [
                    Icon(
                      LucideIcons.fileCode2,
                      size: 15,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      widget.file.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
          actions: widget.mobileIntegrated
              ? [
                  IconButton(
                    tooltip: 'Menú de archivos',
                    onPressed: widget.onOpenFiles,
                    color: const Color(0xFF6E6E73),
                    icon: const Icon(LucideIcons.folder, size: 21),
                  ),
                  IconButton(
                    tooltip: _editingMode ? 'Modo lectura' : 'Modo edición',
                    onPressed: () => setState(() => _editingMode = !_editingMode),
                    color: const Color(0xFF6E6E73),
                    icon: Icon(_editingMode ? LucideIcons.pencil : LucideIcons.eye, size: 21),
                  ),
                  IconButton(
                    tooltip: 'Vista previa',
                    onPressed: widget.onMobilePreviewRequested == null
                        ? null
                        : () => unawaited(_openMobilePreview()),
                    color: const Color(0xFF6E6E73),
                    icon: const Icon(LucideIcons.monitorPlay, size: 21),
                  ),
                ]
              : [
                  IconButton(
                    tooltip: 'Buscar en el archivo',
              onPressed: _controller.showSearch,
              icon: const Icon(LucideIcons.search),
            ),
            IconButton(
              tooltip: 'Deshacer',
              onPressed: _undoController.value.canUndo
                  ? _undoController.undo
                  : null,
              icon: const Icon(LucideIcons.undo2),
            ),
            IconButton(
              tooltip: 'Rehacer',
              onPressed: _undoController.value.canRedo
                  ? _undoController.redo
                  : null,
              icon: const Icon(LucideIcons.redo2),
            ),
            IconButton(
              tooltip: 'Copiar archivo',
              onPressed: _copyCurrentFile,
              icon: const Icon(LucideIcons.copy),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton.filled(
                tooltip: _saving ? 'Guardando…' : 'Guardar archivo',
                onPressed: _saving ? null : _saveAndStay,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: NumiLoadingAnimation(size: 18),
                      )
                    : const Icon(LucideIcons.save),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (widget.showWorkspaceTabs && widget.mobileIntegrated)
                _buildMobileOpenFileTabs(palette),
              if (widget.showWorkspaceTabs && !widget.mobileIntegrated)
                Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    border: Border(bottom: BorderSide(color: palette.border)),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _embeddedWorkspaceTab(
                          palette,
                          'Code',
                          0,
                          LucideIcons.code2,
                          null,
                        ),
                        _embeddedWorkspaceTab(
                          palette,
                          'Preview',
                          1,
                          LucideIcons.monitorPlay,
                          widget.onPreviewRequested,
                        ),
                        _embeddedWorkspaceTab(
                          palette,
                          'Diff',
                          2,
                          LucideIcons.gitCompareArrows,
                          widget.onDiffRequested,
                        ),
                        _embeddedWorkspaceTab(
                          palette,
                          'Terminal',
                          3,
                          LucideIcons.terminal,
                          widget.onTerminalRequested,
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 150,
                          child: Text(
                            widget.file.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: widget.mobileIntegrated ? Colors.white : palette.surface,
                  border: Border(bottom: BorderSide(color: palette.border)),
                ),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.code2,
                      size: 16,
                      color: widget.mobileIntegrated
                          ? const Color(0xFF007AFF)
                          : palette.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _languageLabel,
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(width: 1, height: 18, color: palette.border),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _dirty ? 'Cambios sin guardar' : 'Versión guardada',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: _dirty
                              ? const Color(0xFFFFC857)
                              : palette.textSecondary,
                          fontWeight: _dirty
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Herramientas del editor',
                      icon: const Icon(LucideIcons.ellipsis, size: 20),
                      onSelected: (action) {
                        switch (action) {
                          case 'comment':
                            _controller.commentOutOrUncommentSelection();
                            break;
                          case 'indent':
                            _controller.indentSelection();
                            break;
                          case 'outdent':
                            _controller.outdentSelection();
                            break;
                          case 'fold_imports':
                            _controller.foldImports();
                            break;
                          case 'fix':
                            _applyAvailableQuickFixes();
                            break;
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'comment',
                          child: Text('Comentar / descomentar selección'),
                        ),
                        PopupMenuItem(
                          value: 'indent',
                          child: Text('Indentar selección'),
                        ),
                        PopupMenuItem(
                          value: 'outdent',
                          child: Text('Quitar indentación'),
                        ),
                        PopupMenuItem(
                          value: 'fold_imports',
                          child: Text('Plegar imports'),
                        ),
                        PopupMenuItem(
                          value: 'fix',
                          child: Text('Aplicar correcciones rápidas'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (_statusMessage != null && !widget.mobileIntegrated)
                Material(
                  color: palette.accent.withValues(alpha: .10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _fixWasApplied
                              ? LucideIcons.wandSparkles
                              : LucideIcons.info,
                          size: 15,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _statusMessage!,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Cerrar aviso',
                          onPressed: () => setState(() {
                            _statusMessage = null;
                            _fixWasApplied = false;
                          }),
                          icon: const Icon(LucideIcons.x, size: 16),
                        ),
                      ],
                    ),
                  ),
                ),
              if (!widget.mobileIntegrated &&
                  _fixWasApplied &&
                  _lastDiffBefore != null &&
                  _lastDiffAfter != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              LucideIcons.code2,
                              size: 15,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                'Corrección aplicada en vivo',
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Cerrar diff',
                              onPressed: () => setState(() {
                                _fixWasApplied = false;
                                _lastDiffBefore = null;
                                _lastDiffAfter = null;
                              }),
                              icon: const Icon(LucideIcons.x, size: 15),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x1AEF4444),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Row(
                            children: [
                              const Text(
                                '−',
                                style: TextStyle(
                                  color: Color(0xFFEF4444),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _lastDiffBefore!,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    color: Color(0xFFEF4444),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x1A22C55E),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Row(
                            children: [
                              const Text(
                                '+',
                                style: TextStyle(
                                  color: Color(0xFF22C55E),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _lastDiffAfter!,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    color: Color(0xFF22C55E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: Container(
                  color: widget.mobileIntegrated ? Colors.white : palette.surface,
                  child: AbsorbPointer(
                  absorbing: widget.mobileIntegrated && !_editingMode,
                  child: CodeTheme(
                    data: CodeThemeData(styles: syntaxTheme),
                    child: CodeField(
                      controller: _controller,
                      undoController: _undoController,
                      focusNode: _editorFocusNode,
                      expands: true,
                      wrap: false,
                      background: widget.mobileIntegrated ? Colors.white : palette.surface,
                      cursorColor: const Color(0xFF007AFF),
                      padding: const EdgeInsets.fromLTRB(8, 10, 12, 28),
                      textStyle: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: widget.mobileIntegrated ? 11 : 14,
                        height: widget.mobileIntegrated ? 1.45 : 1.55,
                        color: const Color(0xFF242424),
                      ),
                      gutterStyle: GutterStyle(
                        width: widget.mobileIntegrated ? 34 : 80,
                        margin: widget.mobileIntegrated ? 5 : 10,
                        background: widget.mobileIntegrated
                            ? Colors.white
                            : palette.surface,
                        textStyle: TextStyle(
                          fontSize: widget.mobileIntegrated ? 10 : 12,
                          color: const Color(0xFF8E8E93),
                        ),
                        showLineNumbers: true,
                        showErrors: !widget.mobileIntegrated,
                        showFoldingHandles: !widget.mobileIntegrated,
                      ),
                      decoration: BoxDecoration(
                        color: widget.mobileIntegrated
                            ? Colors.white
                            : palette.surface,
                        border: Border.all(
                          color: widget.mobileIntegrated
                              ? Colors.white
                              : palette.border,
                        ),
                      ),
                    ),
                  ),
                ),
                ),
              ),
              if (!widget.mobileIntegrated)
                Container(
                padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
                decoration: BoxDecoration(
                  color: palette.surfaceAlt,
                  border: Border(top: BorderSide(color: palette.border)),
                ),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.listTree,
                      size: 14,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '$_lineCount líneas',
                      style: TextStyle(
                        fontSize: 11,
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '$_characterCount caracteres',
                      style: TextStyle(
                        fontSize: 11,
                        color: palette.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Ctrl/Cmd+Z · Deshacer',
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.mobileIntegrated)
                _buildCoderPromptComposer(palette)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 9, 12, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _askCoderToRepair,
                      icon: const Icon(LucideIcons.wandSparkles, size: 18),
                      label: const Text('Guardar y corregir con Coder'),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                        foregroundColor: palette.isDark
                            ? Colors.black
                            : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
