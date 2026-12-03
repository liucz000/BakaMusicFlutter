String qualityAbbreviation(String quality) =>
    const {
      '96k': 'LQ',
      '128k': 'LQ',
      '192k': 'MQ',
      '320k': 'HQ',
      'flac': 'SQ',
      'flac24bit': 'HR',
      'hires': 'HR',
      'vinyl': 'VN',
      'dolby': 'DB',
      'dts': 'DX',
      'atmos': 'AT',
      'atmos_plus': 'AP',
      'atmos_pro': 'PR',
      'master': 'MS',
    }[quality.toLowerCase()] ??
    'HQ';

/// Recognize native local-file tiers without guessing from bitrate or format.
String? localQualityAbbreviation(Object? quality) =>
    const {'LQ', 'MQ', 'HQ', 'SQ', 'HR'}.contains(quality)
    ? quality as String
    : null;
