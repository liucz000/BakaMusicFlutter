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
      'dts': 'DTS:X',
      'atmos': 'AT',
      'atmos_plus': 'A+',
      'master': 'MS',
    }[quality.toLowerCase()] ??
    'HQ';
