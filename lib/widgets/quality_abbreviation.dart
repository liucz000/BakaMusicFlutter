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
      'atmos_ultra': 'UL',
      'master': 'MS',
    }[quality.toLowerCase()] ??
    'HQ';
