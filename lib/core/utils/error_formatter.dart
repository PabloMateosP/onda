String formatUserError(Object error, {int maxLength = 120}) {
  final raw = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (raw.isEmpty) return 'Ha ocurrido un error inesperado.';

  final lower = raw.toLowerCase();

  if (lower.contains('cancelled') || lower.contains('cancelada')) {
    return 'Descarga cancelada.';
  }
  if (lower.contains('recaptcha') ||
      lower.contains('captcha') ||
      lower.contains('http 429') ||
      lower.contains('status code of 429')) {
    return 'YouTube pidió verificación temporal. Inténtalo en unos minutos.';
  }
  if (lower.contains('socketexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('network is unreachable') ||
      lower.contains('connection refused') ||
      lower.contains('connection reset') ||
      lower.contains('connection closed') ||
      lower.contains('connectionerror') ||
      lower.contains('software caused connection abort')) {
    return 'Sin conexión o Wi-Fi inestable. Reintenta cuando tengas señal.';
  }
  if (lower.contains('timeout') || lower.contains('timed out')) {
    return 'La conexión tardó demasiado. Comprueba tu señal y reintenta.';
  }
  if (lower.contains('403') ||
      lower.contains('410') ||
      lower.contains('forbidden')) {
    return 'El enlace temporal caducó. Reintenta la descarga.';
  }
  if (lower.contains('404') ||
      lower.contains('unavailable') ||
      lower.contains('no disponible')) {
    return 'La canción no está disponible en YouTube.';
  }
  if (lower.contains('no encontró streams') ||
      lower.contains('audio descargable')) {
    return 'No se encontró audio descargable para esta canción.';
  }
  if (lower.contains('límite') ||
      lower.contains('espacio') ||
      lower.contains('cuota')) {
    return _truncate(raw, maxLength);
  }

  var clean = raw
      .replaceFirst(RegExp(r'^Exception:\s*'), '')
      .replaceFirst(RegExp(r'^NewPipeQueryException\([^)]*\):\s*'), '')
      .replaceFirst(RegExp(r'^PlatformException\([^,]+,\s*'), '')
      .replaceFirst(RegExp(r'^DioException\s*\[[^\]]*\]:\s*'), '')
      .trim();

  // Quitar sufijo ", null, ...)" de PlatformException si quedó
  if (raw.startsWith('PlatformException(') && clean.contains(', null')) {
    clean = clean.split(', null').first.trim();
  }

  if (clean.isEmpty) return 'Error de red o del servidor. Inténtalo de nuevo.';
  return _truncate(clean, maxLength);
}

String _truncate(String text, int maxLength) {
  if (text.length <= maxLength) return text;
  return '${text.substring(0, maxLength - 1).trimRight()}…';
}
