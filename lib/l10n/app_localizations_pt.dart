// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get cancel => 'Cancelar';

  @override
  String get close => 'Fechar';

  @override
  String get retry => 'Tentar de novo';

  @override
  String get gotIt => 'Entendi';

  @override
  String get done => 'Pronto';

  @override
  String get settings => 'Configurações';

  @override
  String get filters => 'Filtros';

  @override
  String segmentLabel(int number) {
    return 'Trecho $number';
  }

  @override
  String segmentReplacing(String label) {
    return '$label, será substituído';
  }

  @override
  String get deleteAllTitle => 'Apagar todos os trechos?';

  @override
  String deleteAllBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Os $count trechos gravados serão apagados. Não é possível desfazer.',
      one: 'O trecho gravado será apagado. Não é possível desfazer.',
    );
    return '$_temp0';
  }

  @override
  String get deleteAll => 'Apagar tudo';

  @override
  String get deleteAllTooltip => 'Apagar todos os trechos';

  @override
  String get deleteLastSegment => 'Apagar último trecho';

  @override
  String deleteSegment(int number) {
    return 'Apagar trecho $number';
  }

  @override
  String get torchUnavailable => 'Flash só com a câmera traseira';

  @override
  String get torchTurnOff => 'Desligar flash';

  @override
  String get torchTurnOn => 'Flash ao gravar';

  @override
  String get preparingVideo => 'Preparando o vídeo…';

  @override
  String recordToReplace(int number) {
    return 'Grave para substituir o trecho $number';
  }

  @override
  String get finishTooltip => 'Pronto: juntar trechos';

  @override
  String get swapCameras => 'Trocar câmeras';

  @override
  String get switchCamera => 'Mudar câmera';

  @override
  String get dualCameras => '2 câmeras';

  @override
  String get dualCamerasTooltip => 'Gravar com as duas câmeras';

  @override
  String get gestures => 'Gestos';

  @override
  String get gesturesTurnOn => 'Gravar com gestos da mão';

  @override
  String get gesturesHelpTitle => 'Grave com gestos';

  @override
  String get gesturesHelpBody =>
      'Mostre a mão para a câmera e segure o gesto por um momento. Com a câmera traseira, o flash pisca para confirmar.';

  @override
  String get errorPermissions => 'É preciso acesso à câmera e ao microfone.';

  @override
  String get errorBeautyNoFace =>
      'Nenhum rosto foi detectado na foto; os efeitos de beleza não foram aplicados.';

  @override
  String get errorBeautyFailed =>
      'Não foi possível aplicar os efeitos de beleza; a foto ficou como tirada.';

  @override
  String get errorBeautyVideo =>
      'Não foi possível aplicar os efeitos de beleza ao vídeo; ele ficou como gravado.';

  @override
  String get errorCameraOpen =>
      'Não foi possível abrir a câmera ou o microfone.';

  @override
  String get errorStart =>
      'Não foi possível iniciar a gravação. Tente de novo.';

  @override
  String get errorStop => 'Nada foi gravado. Grave um pouco mais.';

  @override
  String get errorImportTooLong => 'O vídeo é mais longo que o tempo restante.';

  @override
  String get errorImport => 'Não foi possível usar esse vídeo.';

  @override
  String get errorBackground => 'Não foi possível aplicar o fundo.';

  @override
  String get errorDualUnsupported =>
      'Este celular não permite usar as duas câmeras ao mesmo tempo.';

  @override
  String errorDualResolution(String resolution) {
    return 'Este celular não grava em $resolution com as duas câmeras. Diminua a resolução em Configurações.';
  }

  @override
  String get errorDualFailed =>
      'Não foi possível usar as duas câmeras ao mesmo tempo.';

  @override
  String replaceSegmentTitle(int number) {
    return 'Substituir trecho $number';
  }

  @override
  String get rerecord => 'Gravar de novo';

  @override
  String get rerecordHint => 'Sua próxima gravação ocupa o lugar dele';

  @override
  String get fromGallery => 'Vídeo da galeria';

  @override
  String get useOtherSegment => 'Usar outro trecho';

  @override
  String get trimHint => 'Arraste as pontas para cortar o início ou o final.';

  @override
  String trimStart(String time) {
    return 'Início $time';
  }

  @override
  String trimKeeps(String duration) {
    return 'Fica $duration';
  }

  @override
  String trimEnd(String time) {
    return 'Fim $time';
  }

  @override
  String get useWholeSegment => 'Usar o trecho inteiro';

  @override
  String trimSegmentTitle(int number) {
    return 'Cortar trecho $number';
  }

  @override
  String segmentTitle(int number, String duration) {
    return 'Trecho $number · $duration';
  }

  @override
  String get replace => 'Substituir';

  @override
  String get trim => 'Cortar';

  @override
  String get delete => 'Apagar';

  @override
  String get apply => 'Aplicar';

  @override
  String get keep => 'Manter';

  @override
  String get recordingValue => 'Gravando';

  @override
  String get recordButtonHint =>
      'Toque para gravar ou mantenha pressionado; deslize para cima para dar zoom';

  @override
  String get pipLabel =>
      'Segunda câmera: toque para trocar, arraste para movê-la';

  @override
  String get yourVideo => 'Seu vídeo';

  @override
  String get newVideo => 'Novo vídeo';

  @override
  String get save => 'Salvar';

  @override
  String get saved => 'Salvo';

  @override
  String get speedLabel => 'Velocidade';

  @override
  String get reactionPill => 'Reagir';

  @override
  String get reactionTooltip =>
      'Reaja a um vídeo da galeria: ele toca em tela cheia enquanto sua câmera grava na janelinha';

  @override
  String get reactionNotice => 'Reagindo a vídeo';

  @override
  String get joiningSegments => 'Juntando trechos…';

  @override
  String get errorExport => 'Não foi possível exportar o vídeo.';

  @override
  String get noSpeech => 'Nenhuma fala foi detectada no vídeo.';

  @override
  String get errorCaptions => 'Não foi possível gerar as legendas.';

  @override
  String get errorGeneric => 'Algo deu errado. Tente de novo.';

  @override
  String get errorSave => 'Não foi possível salvar o vídeo.';

  @override
  String savedToPhotos(String app) {
    return 'Vídeo salvo em Fotos: no $app, escolha o mais recente da sua galeria.';
  }

  @override
  String appNotInstalled(String app) {
    return '$app não está instalado; escolha onde compartilhar.';
  }

  @override
  String get generatingCaptions => 'Gerando legendas…';

  @override
  String get generateCaptions => 'Gerar legendas com IA';

  @override
  String get captionsInVideo => 'Legendas no vídeo';

  @override
  String get captionsOnHint =>
      'Vão aparecer no vídeo que você salvar ou compartilhar.';

  @override
  String get captionsOffHint => 'O vídeo será salvo sem legendas.';

  @override
  String get editText => 'Editar texto';

  @override
  String get shareOn => 'Compartilhar no';

  @override
  String get more => 'Mais';

  @override
  String get changeSettingsTitle => 'Mudar as configurações?';

  @override
  String changeSettingsBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Todos os trechos de um vídeo precisam ter a mesma resolução e os mesmos fps. $count trechos serão apagados.',
      one: 'Todos os trechos de um vídeo precisam ter a mesma resolução e os mesmos fps. 1 trecho será apagado.',
    );
    return '$_temp0';
  }

  @override
  String get change => 'Mudar';

  @override
  String get videoResolution => 'Resolução do vídeo';

  @override
  String get no4kEffects => 'Este celular não grava em 4K com efeitos.';

  @override
  String get no4kDual => 'Este celular não grava em 4K com as duas câmeras.';

  @override
  String get resolutionHint =>
      'Mais resolução = mais qualidade e arquivos maiores.';

  @override
  String get beautyCapHint =>
      'Com beleza ou maquiagem ativas grava-se em 1080p · 30 fps; sua escolha volta ao removê-las.';

  @override
  String get beautyCappedNotice => 'Beleza ativa: gravando em 1080p · 30 fps';

  @override
  String get beautyCapRestoredNotice =>
      'Beleza desativada: de volta à sua qualidade configurada';

  @override
  String get frameRateTitle => 'Quadros por segundo';

  @override
  String get frameRateHint =>
      '24 fps: visual de cinema · 30 fps: padrão · 60 fps: movimento mais suave.';

  @override
  String no60fps(String resolution) {
    return 'Este celular não grava a 60 fps em $resolution.';
  }

  @override
  String get backgrounds => 'Fundos';

  @override
  String get filtersHint =>
      'Remova ou desfoque o fundo atrás de você, ou troque por uma foto ou um vídeo.';

  @override
  String get backgroundNone => 'Nenhum';

  @override
  String get backgroundPhoto => 'Foto';

  @override
  String get backgroundVideo => 'Vídeo';

  @override
  String get backgroundBlur => 'Desfocar';

  @override
  String blurAmount(int percent) {
    return 'Desfoque $percent %';
  }

  @override
  String get beauty => 'Beleza';

  @override
  String get beautyHint => 'Suavize a pele e ilumine o rosto.';

  @override
  String get beautySmoothing => 'Suavizar';

  @override
  String get beautyBrightness => 'Iluminar';

  @override
  String get beautyReset => 'Redefinir';

  @override
  String get beautyLookHint => 'Aplicado a cada foto assim que você a tira.';

  @override
  String get beautyAppearance => 'Aparência';

  @override
  String get beautyOff => 'Desativado';

  @override
  String beautyAmount(String filter, int percent) {
    return '$filter $percent %';
  }

  @override
  String get editCaptions => 'Editar legendas';

  @override
  String get noCaptionsLeft => 'Não restam legendas.';

  @override
  String get removePhrase => 'Remover esta frase';

  @override
  String get modeVideo => 'Vídeo';

  @override
  String get modePhoto => 'Foto';

  @override
  String get takePhoto => 'Tirar foto';

  @override
  String get countdownCancelHint => 'Toque para cancelar';

  @override
  String get photoSaved => 'Salva em Fotos';

  @override
  String get photoSaveFailed => 'Não foi possível salvar a foto.';

  @override
  String get photoShare => 'Compartilhar';

  @override
  String get photoSave => 'Salvar';

  @override
  String get photoDelete => 'Apagar';

  @override
  String photoLabel(int number) {
    return 'Foto $number';
  }

  @override
  String get deleteAllPhotosTitle => 'Apagar todas as fotos?';

  @override
  String deleteAllPhotosBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'As $count fotos serão apagadas. As fotos já salvas na sua galeria continuam lá.',
      one: 'A foto será apagada. As fotos já salvas na sua galeria continuam lá.',
    );
    return '$_temp0';
  }

  @override
  String get deleteAllPhotosTooltip => 'Apagar todas as fotos';

  @override
  String get saveAllPhotosTooltip => 'Salvar todas as fotos';

  @override
  String photosSavedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fotos salvas',
      one: '1 foto salva',
    );
    return '$_temp0';
  }

  @override
  String photosSaveFailedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fotos não puderam ser salvas',
      one: '1 foto não pôde ser salva',
    );
    return '$_temp0';
  }

  @override
  String deletePhotoLabel(int number) {
    return 'Apagar foto $number';
  }

  @override
  String deleteSegmentLabel(int number) {
    return 'Apagar fragmento $number';
  }

  @override
  String get errorPhoto => 'Não foi possível tirar a foto. Tente de novo.';

  @override
  String get gestureActionsHint =>
      'Escolha um sinal para cada ação; cada sinal faz uma coisa só. O mesmo sinal grava e para.';

  @override
  String get tourSkip => 'Pular';

  @override
  String tourStepOf(int current, int total) {
    return '$current de $total';
  }

  @override
  String get tourRecordTitle => 'Grave seu primeiro fragmento';

  @override
  String get tourRecordBody =>
      'Toque no botão para começar a gravar e toque de novo para parar. Também dá para segurar.';

  @override
  String get tourDeleteTitle => 'Apague o que não gostar';

  @override
  String get tourDeleteBody =>
      'Cada fragmento aparece aqui. Toque no ✕ da miniatura para apagar o de teste.';

  @override
  String get tourPhotoModeTitle => 'Também tira fotos';

  @override
  String get tourPhotoModeBody => 'Toque em Foto para trocar de modo.';

  @override
  String get tourShutterTitle => 'Tire uma foto';

  @override
  String get tourShutterBody =>
      'Toque no obturador. As fotos têm sua própria tira, com ✕ para apagar e um botão para salvar todas.';

  @override
  String get tourToolsTitle => 'Suas ferramentas';

  @override
  String get tourToolsBody =>
      'Filtros e beleza, teleprompter, as 2 câmeras ao mesmo tempo e reagir a um vídeo moram aqui.';

  @override
  String get tourSettingsTitle => 'Tudo pronto';

  @override
  String get tourSettingsBody =>
      'Em Configurações você ajusta qualidade, FPS e os gestos de mão (✋ ✌️ 👍 e mais) para controlar a câmera sem tocar nela. No fim, ✓ une seus fragmentos.';

  @override
  String get crashNoticeTitle => 'Algo deu errado da última vez';

  @override
  String get crashNoticeBody =>
      'O app registrou um erro na sessão anterior. Compartilhe o relatório de diagnóstico para que possa ser corrigido; nada sai do telefone sem você escolher o destino.';

  @override
  String get crashNoticeShare => 'Compartilhar relatório';

  @override
  String get crashNoticeLater => 'Agora não';

  @override
  String get gestureActionCapture => 'Capturar / Parar';

  @override
  String get gestureActionSwitchCamera => 'Trocar câmera';

  @override
  String get gestureNoSign => 'Nenhum';

  @override
  String get gestureActionNone => 'Nada';

  @override
  String get gestureDoesCapture =>
      'Começa ou para o fragmento; no modo foto inicia ou cancela a contagem';

  @override
  String get gestureDoesSwitchCamera => 'Troca a câmera';

  @override
  String get gestureDoesNone => 'Não faz nada (mude em Configurações)';

  @override
  String get teleprompter => 'Teleprompter';

  @override
  String get teleprompterHint =>
      'Leia um roteiro na tela enquanto grava um vídeo.';

  @override
  String get teleprompterEnable => 'Mostrar teleprompter';

  @override
  String get teleprompterScripts => 'Roteiros';

  @override
  String get teleprompterNewScript => 'Novo roteiro';

  @override
  String get teleprompterQuickPaste => 'Colar rápido';

  @override
  String get teleprompterQuickHint => 'Temporário — apagado ao fechar o app';

  @override
  String get teleprompterClearText => 'Apagar todo o texto';

  @override
  String get teleprompterScriptName => 'Nome';

  @override
  String get teleprompterScriptText => 'Roteiro';

  @override
  String get teleprompterSave => 'Salvar';

  @override
  String teleprompterDeleteConfirm(String name) {
    return 'Apagar \"$name\"?';
  }

  @override
  String get teleprompterSpeed => 'Velocidade';

  @override
  String get teleprompterFontSize => 'Tamanho do texto';

  @override
  String get teleprompterPlay => 'Reproduzir';

  @override
  String get teleprompterPause => 'Pausar';

  @override
  String get teleprompterRestart => 'Voltar ao início';

  @override
  String get teleprompterNoScript =>
      'Nenhum roteiro escolhido ainda. Cole um ou crie um novo.';

  @override
  String get teleprompterVoiceFollow => 'Seguir minha voz';

  @override
  String get beautyEdit => 'Beleza';

  @override
  String get beautyTabRetouch => 'Retoque';

  @override
  String get beautyTabFace => 'Rosto';

  @override
  String get beautyTabFeatures => 'Traços';

  @override
  String get beautyTabMakeup => 'Maquiagem';

  @override
  String get beautyTabLooks => 'Looks';

  @override
  String get beautySmooth => 'Suavizar';

  @override
  String get beautyBlemishesAi => 'Espinhas (IA)';

  @override
  String get beautyClarity => 'Nitidez';

  @override
  String get beautyBrightEyes => 'Olhos brilhantes';

  @override
  String get beautyDarkCircles => 'Olheiras';

  @override
  String get beautySmileLines => 'Bigode chinês';

  @override
  String get beautyTeeth => 'Dentes';

  @override
  String get beautyFaceSlim => 'Afinar';

  @override
  String get beautySmallFace => 'Rosto pequeno';

  @override
  String get beautyVShape => 'Formato V';

  @override
  String get beautyFaceWidth => 'Largura';

  @override
  String get beautyCheekbones => 'Maçãs do rosto';

  @override
  String get beautyJaw => 'Mandíbula';

  @override
  String get beautyChin => 'Queixo';

  @override
  String get beautyShorten => 'Encurtar';

  @override
  String get beautyForehead => 'Testa';

  @override
  String get beautyUpperThird => 'Terço superior';

  @override
  String get beautyMiddleThird => 'Terço médio';

  @override
  String get beautyLowerThird => 'Terço inferior';

  @override
  String get beautyEyeSize => 'Olhos: tamanho';

  @override
  String get beautyEyeDistance => 'Olhos: distância';

  @override
  String get beautyEyeHeight => 'Olhos: altura';

  @override
  String get beautyEyeSlant => 'Olhos: inclinação';

  @override
  String get beautyEyeInnerCorner => 'Olhos: canto interno';

  @override
  String get beautyNoseWidth => 'Nariz: largura';

  @override
  String get beautyNoseBridge => 'Nariz: ponte';

  @override
  String get beautyNoseLength => 'Nariz: comprimento';

  @override
  String get beautyNoseRoot => 'Nariz: raiz';

  @override
  String get beautyNoseTip => 'Nariz: ponta';

  @override
  String get beautyMouthSize => 'Boca: tamanho';

  @override
  String get beautyMouthWidth => 'Boca: largura';

  @override
  String get beautyMouthHeight => 'Boca: altura';

  @override
  String get beautySmile => 'Sorriso';

  @override
  String get beautyLips => 'Lábios';

  @override
  String get beautyMouthLopsided => 'Boca torta';

  @override
  String get beautyBrowHeight => 'Sobrancelhas: altura';

  @override
  String get beautyBrowDistance => 'Sobrancelhas: distância';

  @override
  String get beautyBrowTilt => 'Sobrancelhas: inclinação';

  @override
  String get beautyBrowArch => 'Sobrancelhas: arco';

  @override
  String get beautyMkLips => 'Batom';

  @override
  String get beautyMkBlush => 'Blush';

  @override
  String get beautyMkEyeshadow => 'Sombra';

  @override
  String get beautyMkEyeliner => 'Delineador';

  @override
  String get beautyMkBrows => 'Sobrancelhas';

  @override
  String get beautyMkContour => 'Contorno';

  @override
  String get beautyMkHighlight => 'Iluminador';

  @override
  String get beautyPresetNatural => 'Natural';

  @override
  String get beautyPresetSoftGlam => 'Soft Glam';

  @override
  String get beautyPresetGentleman => 'Cavalheiro';

  @override
  String get beautyPresetFoxyEyes => 'Olhar felino';

  @override
  String get beautyAllFaces => 'Todos';

  @override
  String beautyFaceN(int number) {
    return 'Rosto $number';
  }

  @override
  String get beautyDetecting => 'Detectando rostos…';

  @override
  String get beautyNoFaces =>
      'Nenhum rosto encontrado: só a Nitidez se aplica.';

  @override
  String get beautySaving => 'Salvando…';

  @override
  String get beautyCompareHint => 'Toque e segure a foto para ver a original';

  @override
  String get beautySaveFailed => 'Não foi possível salvar a foto editada.';

  @override
  String get beautyAiUnavailable =>
      'O retoque com IA não está disponível neste aparelho.';

  @override
  String get beautyDiscardTitle => 'Descartar as edições?';

  @override
  String get beautyDiscard => 'Descartar';

  @override
  String get beautyPersistTitle => 'Manter beleza entre sessões';

  @override
  String get beautyPersistHint =>
      'Desligado: filtros e maquiagem começam limpos a cada início.';

  @override
  String get teleprompterScreenMode => 'Modo tela';

  @override
  String get teleprompterInvertColors => 'Inverter cores';

  @override
  String get teleprompterHide => 'Ocultar teleprompter';

  @override
  String get diagnosticsTitle => 'Relatório de diagnóstico';

  @override
  String get diagnosticsHint =>
      'Compartilhe o registro de erros do app para ajudar a corrigir problemas.';

  @override
  String get diagnosticsEmpty => 'Nenhum erro registrado.';

  @override
  String get welcomeTitle1 => 'Grave por fragmentos';

  @override
  String get welcomeBody1 =>
      'Segure ou toque no botão para gravar. Pause quando quiser e continue: os fragmentos se unem em um só vídeo. Toque em um fragmento para cortar, refazer ou apagar.';

  @override
  String get welcomeTitle2 => 'Ferramentas de criador';

  @override
  String get welcomeBody2 =>
      'Filtros e fundos, beleza, teleprompter para seu roteiro, as duas câmeras ao mesmo tempo, gestos de mão e vídeos de reação — tudo na tela da câmera.';

  @override
  String get welcomeTitle3 => 'O que você quer criar?';

  @override
  String get welcomeBody3 =>
      'Entre direto em um modo, ou simplesmente grave. Ao terminar: legendas com IA, velocidade, salvar ou compartilhar.';

  @override
  String get welcomeNext => 'Avançar';

  @override
  String get quickJustRecord => 'Só gravar';

  @override
  String get quickTeleprompter => 'Tutorial ou discurso';

  @override
  String get quickTeleprompterHint => 'Leia seu roteiro com o teleprompter.';

  @override
  String get quickReaction => 'Reagir a um vídeo';

  @override
  String get quickReactionHint => 'Sua câmera sobre um vídeo da galeria.';

  @override
  String get quickDual => 'Vlog com 2 câmeras';

  @override
  String get quickDualHint => 'Frontal e traseira ao mesmo tempo.';

  @override
  String get quickGuideTitle => 'Guia rápido';

  @override
  String get quickGuideHint => 'Veja de novo como o app funciona.';

  @override
  String get openSystemSettings => 'Abrir Ajustes';
}
