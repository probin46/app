import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../utils/verified_badge.dart';
import '../../widgets/custom_emoji_picker.dart';
import '../../services/cloudinary_service.dart';
import 'luma_premium_screen.dart';
import 'user_qr_screen.dart';
import 'devices_screen.dart';
import '../../utils/luma_toast.dart';
import '../../services/account_manager.dart';
import '../../services/premium_access.dart';

const String _cloudName = 'dn2mwp1lc';
const String _uploadPreset = 'aura_chat';

const List<String> _emojiOptions = [
  '😀', '😎', '🥳', '😍', '🤩', '😇', '🤓', '😜',
  '🥰', '😴', '🤠', '👻', '👽', '🤖', '💀', '🎃',
  '🐶', '🐱', '🦊', '🐼', '🦁', '🐯', '🐸', '🐵',
  '🦄', '🐙', '🦋', '🐢', '🔥', '⭐', '🌈', '🌸',
  '🍕', '🍔', '🍩', '⚽', '🎮', '🎧', '🚀', '💎',
];

const List<Color> _emojiBackgrounds = [
  Color(0xFF6C63FF),
  Color(0xFFFF6B6B),
  Color(0xFF2EC4B6),
  Color(0xFFFFB703),
  Color(0xFF3A86FF),
  Color(0xFFFB5607),
  Color(0xFF8338EC),
  Color(0xFF222222),
];

bool _isVideoUrl(String? url) {
  if (url == null) return false;
  final u = url.toLowerCase().split('?').first;
  return u.endsWith('.mp4') || u.endsWith('.mov') || u.endsWith('.webm');
}

class AppLocalizations {
  static String currentLanguage = 'en';

  static final Map<String, Map<String, String>> _translations = {
    'en': {
      'settings': 'Settings',
      'account': 'Account',
      'security_change_number': 'Security, change number',
      'privacy': 'Privacy',
      'block_contacts': 'Block contacts, disappearing messages',
      'avatar': 'Avatar',
      'create_edit_photo': 'Photo, emoji, GIF or video',
      'chats': 'Chats',
      'theme_wallpapers': 'Theme, wallpapers, chat history',
      'notifications': 'Notifications',
      'message_group_call_tones': 'Message, group & call tones',
      'storage_and_data': 'Storage and Data',
      'network_usage': 'Network usage, auto-download',
      'app_language': 'App Language',
      'english_default': 'English (device default)',
      'log_out': 'Log Out',
      'version': 'Luma Chat v1.0.0',
      'select_language': 'Select Language',
      'cancel': 'Cancel',
      'preferences': 'Preferences',
      'save': 'Save',
      'accounts': 'Accounts',
      'add_account': 'Add account',
      'add_account_sub': 'Sign in with another number (max 2)',
      'luma_premium': 'Luma Premium',
    },
    'es': {
      'settings': 'Ajustes',
      'account': 'Cuenta',
      'security_change_number': 'Seguridad, cambiar número',
      'privacy': 'Privacidad',
      'block_contacts': 'Bloquear contactos, mensajes temporales',
      'avatar': 'Avatar',
      'create_edit_photo': 'Foto, emoji, GIF o video',
      'chats': 'Chats',
      'theme_wallpapers': 'Tema, fondos de pantalla, historial',
      'notifications': 'Notificaciones',
      'message_group_call_tones': 'Tonos de mensajes, grupos y llamadas',
      'storage_and_data': 'Almacenamiento y datos',
      'network_usage': 'Uso de red, descarga automática',
      'app_language': 'Idioma de la app',
      'log_out': 'Cerrar sesión',
      'select_language': 'Seleccionar idioma',
      'cancel': 'Cancelar',
      'preferences': 'Preferencias',
      'save': 'Guardar',
      'accounts': 'Cuentas',
      'add_account': 'Añadir cuenta',
      'add_account_sub': 'Inicia sesión con otro número (máx. 2)',
    },
    'fr': {
      'settings': 'Paramètres',
      'account': 'Compte',
      'security_change_number': 'Sécurité, changer de numéro',
      'privacy': 'Confidentialité',
      'block_contacts': 'Contacts bloqués, messages éphémères',
      'avatar': 'Avatar',
      'create_edit_photo': 'Photo, emoji, GIF ou vidéo',
      'chats': 'Discussions',
      'theme_wallpapers': 'Thème, fonds d\'écran, historique',
      'notifications': 'Notifications',
      'message_group_call_tones': 'Sons des messages, groupes et appels',
      'storage_and_data': 'Stockage et données',
      'network_usage': 'Utilisation du réseau, téléchargement auto',
      'app_language': 'Langue de l\'application',
      'log_out': 'Se déconnecter',
      'select_language': 'Choisir la langue',
      'cancel': 'Annuler',
      'preferences': 'Préférences',
      'save': 'Enregistrer',
      'accounts': 'Comptes',
      'add_account': 'Ajouter un compte',
      'add_account_sub': 'Connectez un autre numéro (2 max)',
    },
    'de': {
      'settings': 'Einstellungen',
      'account': 'Konto',
      'security_change_number': 'Sicherheit, Nummer ändern',
      'privacy': 'Datenschutz',
      'block_contacts': 'Kontakte blockieren, verschwindende Nachrichten',
      'avatar': 'Avatar',
      'create_edit_photo': 'Foto, Emoji, GIF oder Video',
      'chats': 'Chats',
      'theme_wallpapers': 'Design, Hintergründe, Chatverlauf',
      'notifications': 'Benachrichtigungen',
      'message_group_call_tones': 'Nachrichten-, Gruppen- und Anruftöne',
      'storage_and_data': 'Speicher und Daten',
      'network_usage': 'Netzwerknutzung, Auto-Download',
      'app_language': 'App-Sprache',
      'log_out': 'Abmelden',
      'select_language': 'Sprache auswählen',
      'cancel': 'Abbrechen',
      'preferences': 'Einstellungen',
      'save': 'Speichern',
      'accounts': 'Konten',
      'add_account': 'Konto hinzufügen',
      'add_account_sub': 'Mit einer anderen Nummer anmelden (max. 2)',
    },
    'pt': {
      'settings': 'Configurações',
      'account': 'Conta',
      'security_change_number': 'Segurança, alterar número',
      'privacy': 'Privacidade',
      'block_contacts': 'Bloquear contatos, mensagens temporárias',
      'avatar': 'Avatar',
      'create_edit_photo': 'Foto, emoji, GIF ou vídeo',
      'chats': 'Conversas',
      'theme_wallpapers': 'Tema, planos de fundo, histórico',
      'notifications': 'Notificações',
      'message_group_call_tones': 'Sons de mensagens, grupos e chamadas',
      'storage_and_data': 'Armazenamento e dados',
      'network_usage': 'Uso de rede, download automático',
      'app_language': 'Idioma do app',
      'log_out': 'Sair',
      'select_language': 'Selecionar idioma',
      'cancel': 'Cancelar',
      'preferences': 'Preferências',
      'save': 'Salvar',
      'accounts': 'Contas',
      'add_account': 'Adicionar conta',
      'add_account_sub': 'Entre com outro número (máx. 2)',
    },
    'it': {
      'settings': 'Impostazioni',
      'account': 'Account',
      'security_change_number': 'Sicurezza, cambia numero',
      'privacy': 'Privacy',
      'block_contacts': 'Blocca contatti, messaggi effimeri',
      'avatar': 'Avatar',
      'create_edit_photo': 'Foto, emoji, GIF o video',
      'chats': 'Chat',
      'theme_wallpapers': 'Tema, sfondi, cronologia',
      'notifications': 'Notifiche',
      'message_group_call_tones': 'Suoni di messaggi, gruppi e chiamate',
      'storage_and_data': 'Archiviazione e dati',
      'network_usage': 'Uso della rete, download automatico',
      'app_language': 'Lingua dell\'app',
      'log_out': 'Esci',
      'select_language': 'Seleziona lingua',
      'cancel': 'Annulla',
      'preferences': 'Preferenze',
      'save': 'Salva',
      'accounts': 'Account',
      'add_account': 'Aggiungi account',
      'add_account_sub': 'Accedi con un altro numero (max 2)',
    },
    'ar': {
      'settings': 'الإعدادات',
      'account': 'الحساب',
      'security_change_number': 'الأمان، تغيير الرقم',
      'privacy': 'الخصوصية',
      'block_contacts': 'حظر جهات الاتصال، الرسائل المؤقتة',
      'avatar': 'الصورة الرمزية',
      'create_edit_photo': 'صورة، إيموجي، GIF أو فيديو',
      'chats': 'المحادثات',
      'theme_wallpapers': 'السمة، الخلفيات، سجل المحادثات',
      'notifications': 'الإشعارات',
      'message_group_call_tones': 'نغمات الرسائل والمجموعات والمكالمات',
      'storage_and_data': 'التخزين والبيانات',
      'network_usage': 'استخدام الشبكة، التنزيل التلقائي',
      'app_language': 'لغة التطبيق',
      'log_out': 'تسجيل الخروج',
      'select_language': 'اختر اللغة',
      'cancel': 'إلغاء',
      'preferences': 'التفضيلات',
      'save': 'حفظ',
      'accounts': 'الحسابات',
      'add_account': 'إضافة حساب',
      'add_account_sub': 'سجّل الدخول برقم آخر (حد أقصى 2)',
    },
    'hi': {
      'settings': 'सेटिंग्स',
      'account': 'खाता',
      'security_change_number': 'सुरक्षा, नंबर बदलें',
      'privacy': 'गोपनीयता',
      'block_contacts': 'संपर्क ब्लॉक करें, गायब होने वाले संदेश',
      'avatar': 'अवतार',
      'create_edit_photo': 'फोटो, इमोजी, GIF या वीडियो',
      'chats': 'चैट',
      'theme_wallpapers': 'थीम, वॉलपेपर, चैट इतिहास',
      'notifications': 'सूचनाएं',
      'message_group_call_tones': 'संदेश, ग्रुप और कॉल टोन',
      'storage_and_data': 'स्टोरेज और डेटा',
      'network_usage': 'नेटवर्क उपयोग, ऑटो-डाउनलोड',
      'app_language': 'ऐप की भाषा',
      'log_out': 'लॉग आउट',
      'select_language': 'भाषा चुनें',
      'cancel': 'रद्द करें',
      'preferences': 'प्राथमिकताएं',
      'save': 'सहेजें',
      'accounts': 'खाते',
      'add_account': 'खाता जोड़ें',
      'add_account_sub': 'दूसरे नंबर से लॉग इन करें (अधिकतम 2)',
    },
    'zh': {
      'settings': '设置',
      'account': '账号',
      'security_change_number': '安全、更换号码',
      'privacy': '隐私',
      'block_contacts': '屏蔽联系人、阅后即焚消息',
      'avatar': '头像',
      'create_edit_photo': '照片、表情、GIF 或视频',
      'chats': '聊天',
      'theme_wallpapers': '主题、壁纸、聊天记录',
      'notifications': '通知',
      'message_group_call_tones': '消息、群组和通话铃声',
      'storage_and_data': '存储和数据',
      'network_usage': '网络使用、自动下载',
      'app_language': '应用语言',
      'log_out': '退出登录',
      'select_language': '选择语言',
      'cancel': '取消',
      'preferences': '偏好设置',
      'save': '保存',
      'accounts': '账号管理',
      'add_account': '添加账号',
      'add_account_sub': '使用其他号码登录（最多 2 个）',
    },
    'ja': {
      'settings': '設定',
      'account': 'アカウント',
      'security_change_number': 'セキュリティ、番号変更',
      'privacy': 'プライバシー',
      'block_contacts': '連絡先のブロック、消えるメッセージ',
      'avatar': 'アバター',
      'create_edit_photo': '写真、絵文字、GIF、動画',
      'chats': 'トーク',
      'theme_wallpapers': 'テーマ、壁紙、トーク履歴',
      'notifications': '通知',
      'message_group_call_tones': 'メッセージ、グループ、通話の着信音',
      'storage_and_data': 'ストレージとデータ',
      'network_usage': 'ネットワーク使用状況、自動ダウンロード',
      'app_language': 'アプリの言語',
      'log_out': 'ログアウト',
      'select_language': '言語を選択',
      'cancel': 'キャンセル',
      'preferences': '環境設定',
      'save': '保存',
      'accounts': 'アカウント一覧',
      'add_account': 'アカウントを追加',
      'add_account_sub': '別の番号でログイン（最大2つ）',
    },
    'ko': {
      'settings': '설정',
      'account': '계정',
      'security_change_number': '보안, 번호 변경',
      'privacy': '개인정보 보호',
      'block_contacts': '연락처 차단, 사라지는 메시지',
      'avatar': '아바타',
      'create_edit_photo': '사진, 이모지, GIF 또는 동영상',
      'chats': '채팅',
      'theme_wallpapers': '테마, 배경화면, 채팅 기록',
      'notifications': '알림',
      'message_group_call_tones': '메시지, 그룹, 통화 알림음',
      'storage_and_data': '저장공간 및 데이터',
      'network_usage': '네트워크 사용량, 자동 다운로드',
      'app_language': '앱 언어',
      'log_out': '로그아웃',
      'select_language': '언어 선택',
      'cancel': '취소',
      'preferences': '환경설정',
      'save': '저장',
      'accounts': '계정 목록',
      'add_account': '계정 추가',
      'add_account_sub': '다른 번호로 로그인 (최대 2개)',
    },
    'ru': {
      'settings': 'Настройки',
      'account': 'Аккаунт',
      'security_change_number': 'Безопасность, смена номера',
      'privacy': 'Конфиденциальность',
      'block_contacts': 'Блокировка контактов, исчезающие сообщения',
      'avatar': 'Аватар',
      'create_edit_photo': 'Фото, эмодзи, GIF или видео',
      'chats': 'Чаты',
      'theme_wallpapers': 'Тема, обои, история чатов',
      'notifications': 'Уведомления',
      'message_group_call_tones': 'Звуки сообщений, групп и звонков',
      'storage_and_data': 'Хранилище и данные',
      'network_usage': 'Использование сети, автозагрузка',
      'app_language': 'Язык приложения',
      'log_out': 'Выйти',
      'select_language': 'Выберите язык',
      'cancel': 'Отмена',
      'preferences': 'Предпочтения',
      'save': 'Сохранить',
      'accounts': 'Аккаунты',
      'add_account': 'Добавить аккаунт',
      'add_account_sub': 'Войти с другим номером (макс. 2)',
    },
    'tr': {
      'settings': 'Ayarlar',
      'account': 'Hesap',
      'security_change_number': 'Güvenlik, numara değiştir',
      'privacy': 'Gizlilik',
      'block_contacts': 'Kişileri engelle, kaybolan mesajlar',
      'avatar': 'Avatar',
      'create_edit_photo': 'Fotoğraf, emoji, GIF veya video',
      'chats': 'Sohbetler',
      'theme_wallpapers': 'Tema, duvar kağıtları, sohbet geçmişi',
      'notifications': 'Bildirimler',
      'message_group_call_tones': 'Mesaj, grup ve arama sesleri',
      'storage_and_data': 'Depolama ve veri',
      'network_usage': 'Ağ kullanımı, otomatik indirme',
      'app_language': 'Uygulama dili',
      'log_out': 'Çıkış yap',
      'select_language': 'Dil seçin',
      'cancel': 'İptal',
      'preferences': 'Tercihler',
      'save': 'Kaydet',
      'accounts': 'Hesaplar',
      'add_account': 'Hesap ekle',
      'add_account_sub': 'Başka bir numarayla giriş yap (en fazla 2)',
    },
    'sw': {
      'settings': 'Mipangilio',
      'account': 'Akaunti',
      'security_change_number': 'Usalama, badilisha namba',
      'privacy': 'Faragha',
      'block_contacts': 'Zuia anwani, ujumbe unaopotea',
      'avatar': 'Avatar',
      'create_edit_photo': 'Picha, emoji, GIF au video',
      'chats': 'Gumzo',
      'theme_wallpapers': 'Mandhari, mandhari nyuma, historia ya gumzo',
      'notifications': 'Arifa',
      'message_group_call_tones': 'Milio ya ujumbe, vikundi na simu',
      'storage_and_data': 'Hifadhi na data',
      'network_usage': 'Matumizi ya mtandao, upakuaji otomatiki',
      'app_language': 'Lugha ya programu',
      'log_out': 'Toka',
      'select_language': 'Chagua lugha',
      'cancel': 'Ghairi',
      'preferences': 'Mapendeleo',
      'save': 'Hifadhi',
      'accounts': 'Akaunti',
      'add_account': 'Ongeza akaunti',
      'add_account_sub': 'Ingia kwa namba nyingine (hadi 2)',
    },
    'id': {
      'settings': 'Pengaturan',
      'account': 'Akun',
      'security_change_number': 'Keamanan, ubah nomor',
      'privacy': 'Privasi',
      'block_contacts': 'Blokir kontak, pesan sementara',
      'avatar': 'Avatar',
      'create_edit_photo': 'Foto, emoji, GIF atau video',
      'chats': 'Obrolan',
      'theme_wallpapers': 'Tema, wallpaper, riwayat obrolan',
      'notifications': 'Notifikasi',
      'message_group_call_tones': 'Nada pesan, grup & panggilan',
      'storage_and_data': 'Penyimpanan dan data',
      'network_usage': 'Penggunaan jaringan, unduh otomatis',
      'app_language': 'Bahasa aplikasi',
      'log_out': 'Keluar',
      'select_language': 'Pilih bahasa',
      'cancel': 'Batal',
      'preferences': 'Preferensi',
      'save': 'Simpan',
      'accounts': 'Akun',
      'add_account': 'Tambah akun',
      'add_account_sub': 'Masuk dengan nomor lain (maks. 2)',
    },
    'ha': {
      'settings': 'Saituna',
      'account': 'Asusun',
      'security_change_number': 'Tsaro, canza lamba',
      'privacy': 'Sirri',
      'block_contacts': 'Toshe lambobi, saƙonnin da ke gushewa',
      'avatar': 'Avatar',
      'create_edit_photo': 'Hoto, emoji, GIF ko bidiyo',
      'chats': 'Hira',
      'theme_wallpapers': 'Jigo, fuskar bangon waya, tarihin hira',
      'notifications': 'Sanarwa',
      'message_group_call_tones': 'Sautin saƙo, ƙungiya da kira',
      'storage_and_data': 'Ajiya da bayanai',
      'network_usage': 'Amfani da intanet, saukewa ta atomatik',
      'app_language': 'Harshen manhaja',
      'log_out': 'Fita',
      'select_language': 'Zaɓi harshe',
      'cancel': 'Soke',
      'preferences': 'Zaɓuɓɓuka',
      'save': 'Ajiye',
      'accounts': 'Asusu',
      'add_account': 'Ƙara asusu',
      'add_account_sub': 'Shiga da wata lamba (har guda 2)',
    },
    'yo': {
      'settings': 'Àwọn Ètò',
      'account': 'Àkọọ́lù',
      'security_change_number': 'Ààbò, yí nọ́ńbà padà',
      'privacy': 'Ìpamọ́',
      'block_contacts': 'Dínà àwọn olùbáṣepọ̀, àwọn ìfiránṣẹ́ tó ń parẹ́',
      'avatar': 'Avatar',
      'create_edit_photo': 'Fọ́tò, emoji, GIF tàbí fídíò',
      'chats': 'Àwọn ìjíròrò',
      'theme_wallpapers': 'Àwòrán, ẹ̀hìn ojú-ìwé, ìtàn ìjíròrò',
      'notifications': 'Àwọn ìfitónilétí',
      'message_group_call_tones': 'Ohun ìfiránṣẹ́, ẹgbẹ́ àti ìpè',
      'storage_and_data': 'Ibi ìpamọ́ àti dátà',
      'network_usage': 'Lílo nẹ́tíwọ́ọ̀kì, ìgbàsílẹ̀ aládàáṣe',
      'app_language': 'Èdè ìṣàfilọ́lẹ̀',
      'log_out': 'Jáde',
      'select_language': 'Yan èdè',
      'cancel': 'Fagilé',
      'preferences': 'Àwọn ìfẹ́ràn',
      'save': 'Fipamọ́',
      'accounts': 'Àwọn àkọọ́lù',
      'add_account': 'Fi àkọọ́lù kún',
      'add_account_sub': 'Wọlé pẹ̀lú nọ́ńbà míràn (méjì péré)',
    },
    'ig': {
      'settings': 'Ntọala',
      'account': 'Akaụntụ',
      'security_change_number': 'Nchekwa, gbanwee nọmba',
      'privacy': 'Nzuzo',
      'block_contacts': 'Gbochie kọntaktị, ozi na-efunahụ',
      'avatar': 'Avatar',
      'create_edit_photo': 'Foto, emoji, GIF ma ọ bụ vidiyo',
      'chats': 'Mkparịta ụka',
      'theme_wallpapers': 'Isiokwu, wallpaper, akụkọ mkparịta ụka',
      'notifications': 'Ọkwa',
      'message_group_call_tones': 'Ụda ozi, otu na oku',
      'storage_and_data': 'Nchekwa na data',
      'network_usage': 'Iji netwọk, ibudata na-akpaghị aka',
      'app_language': 'Asụsụ ngwa',
      'log_out': 'Pụọ',
      'select_language': 'Họrọ asụsụ',
      'cancel': 'Kagbuo',
      'preferences': 'Mmasị',
      'save': 'Chekwaa',
      'accounts': 'Akaụntụ',
      'add_account': 'Tinye akaụntụ',
      'add_account_sub': 'Banye site na nọmba ọzọ (nke abụọ naanị)',
    },
  };

  static String get(String key) {
    return _translations[currentLanguage]?[key] ??
        _translations['en']?[key] ??
        key;
  }

  static List<Map<String, String>> get supportedLanguages => [
        {'code': 'en', 'name': 'English'},
        {'code': 'es', 'name': 'Español'},
        {'code': 'fr', 'name': 'Français'},
        {'code': 'de', 'name': 'Deutsch'},
        {'code': 'pt', 'name': 'Português'},
        {'code': 'it', 'name': 'Italiano'},
        {'code': 'ar', 'name': 'العربية'},
        {'code': 'hi', 'name': 'हिन्दी'},
        {'code': 'zh', 'name': '中文'},
        {'code': 'ja', 'name': '日本語'},
        {'code': 'ko', 'name': '한국어'},
        {'code': 'ru', 'name': 'Русский'},
        {'code': 'tr', 'name': 'Türkçe'},
        {'code': 'sw', 'name': 'Kiswahili'},
        {'code': 'id', 'name': 'Bahasa Indonesia'},
        {'code': 'ha', 'name': 'Hausa'},
        {'code': 'yo', 'name': 'Yorùbá'},
        {'code': 'ig', 'name': 'Igbo'},
      ];
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  File? _newProfileImage;
  Uint8List? _newEmojiBytes;
  bool _isUploading = false;
  bool _isPremium = false;
  String? _emojiStatusUrl;
  String? _emojiStatusText;
  String? _verifiedBadgeStyle;
  bool _isVerifiedAccount = false;
  List<_CustomEmoji>? _customEmojis;
  List<SavedAccount> _accounts = [];
  String? _currentUid;

  @override
  void initState() {
    super.initState();
    _loadLanguage();
    _loadUserFlags();
    _loadAccounts();
  }

  // Reads premium flag + current emoji status from the user's Firestore doc
  Future<void> _loadUserFlags() async {
    try {
      final auth = Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = auth.user?.uid ?? auth.mockUserId;
      if (userId == null) return;
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();
      final data = doc.data();
      final verifiedPremium = await hasVerifiedPremiumForCurrentUser(data, forceRefresh: true);
      if (!mounted) return;
      setState(() {
        _isPremium = verifiedPremium;
        _emojiStatusUrl = data?['emoji_status_url'] as String?;
        _emojiStatusText = data?['emoji_status_text'] as String?;
        _verifiedBadgeStyle = data?['verified_badge_style'] as String?;
        _isVerifiedAccount = data?['is_verified'] == true;
      });
    } catch (_) {}
  }


  // =========================================================================
  // MULTI-ACCOUNT (max 2)
  // =========================================================================
  Future<void> _loadAccounts() async {
    try {
      await _loadUserFlags();
      final auth = Provider.of<LumaAuthProvider>(context, listen: false);
      final uid = auth.user?.uid ?? auth.mockUserId;
      if (uid == null) return;
      await AccountManager.upsert(SavedAccount(
        uid: uid,
        name: auth.displayName ?? auth.userName ?? 'Account',
        email: auth.email ?? '',
        photoUrl: auth.userPhotoUrl,
      ), premium: _isPremium);
      final list = await AccountManager.load();
      if (!mounted) return;
      setState(() {
        _accounts = list;
        _currentUid = uid;
      });
    } catch (_) {}
  }

  Future<void> _addAccount() async {
    final limit = _isPremium ? AccountManager.premiumAccountLimit : AccountManager.freeAccountLimit;
    if (!_isPremium || _accounts.length >= limit) {
      _toast(_isPremium ? 'Premium allows up to $limit accounts' : 'Multiple accounts require Luma Premium');
      return;
    }
    await _loadAccounts(); // make sure the current account is saved first
    if (!mounted) return;
    Navigator.pushNamed(context, '/phone_entry');
  }

  Future<void> _switchAccount(SavedAccount acc) async {
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    try {
      await auth.switchAccount(acc.uid); // no login needed
      if (!mounted) return;
      // '/' is AuthRouter: it reloads the session and ChatProvider user
      Navigator.pushNamedAndRemoveUntil(context, '/', (r) => false);
    } catch (e) {
      if (!mounted) return;
      _toast('Could not switch account');
    }
  }

  List<Widget> _accountTiles(ThemeData theme) {
    final others = _accounts.where((a) => a.uid != _currentUid).toList();
    return [
      ...others.map((a) => ListTile(
            leading: CircleAvatar(
              backgroundImage: (a.photoUrl != null &&
                      a.photoUrl!.isNotEmpty &&
                      !_isVideoUrl(a.photoUrl))
                  ? NetworkImage(a.photoUrl!)
                  : null,
              child: (a.photoUrl == null ||
                      a.photoUrl!.isEmpty ||
                      _isVideoUrl(a.photoUrl))
                  ? Text(a.name.isNotEmpty ? a.name[0].toUpperCase() : '?')
                  : null,
            ),
            title: Text(a.name),
            subtitle: Text('Switch to this account'),
            trailing: const Icon(Icons.swap_horiz),
            onTap: () => _switchAccount(a),
          )),
      if (_accounts.length < (_isPremium ? AccountManager.premiumAccountLimit : AccountManager.freeAccountLimit))
        _tile(
          theme,
          icon: Icons.person_add_alt_1_outlined,
          title: AppLocalizations.get('add_account'),
          subtitle: AppLocalizations.get('add_account_sub'),
          onTap: _addAccount,
        ),
    ];
  }

  Future<void> _loadLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLang = prefs.getString('app_language');
    if (savedLang != null && mounted) {
      setState(() => AppLocalizations.currentLanguage = savedLang);
    }
  }

  // =========================================================================
  // AVATAR: options sheet (gallery / camera / emoji / GIF / video)
  // =========================================================================
  void _showAvatarOptions() {
    if (_isUploading) return;
    final theme = Theme.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: theme.dividerColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            _avatarOption(ctx, Icons.photo_library_outlined,
                'Choose from gallery', _openGallery),
            _avatarOption(ctx, Icons.photo_camera_outlined, 'Take a photo',
                _takePhoto),
            _avatarOption(ctx, Icons.emoji_emotions_outlined, 'Use an emoji',
                _pickEmojiAvatar),
            _avatarOption(ctx, Icons.workspace_premium_outlined,
                'Use a premium emoji ⭐', _useCustomEmojiAsAvatar),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _avatarOption(BuildContext sheetCtx, IconData icon, String label,
      Future<void> Function() action) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      onTap: () {
        Navigator.pop(sheetCtx);
        action();
      },
    );
  }

  Future<void> _takePhoto() => _pickImageFrom(ImageSource.camera);

  Future<void> _pickImageFrom(ImageSource source) async {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (picked == null) return;
    final file = File(picked.path);
    setState(() {
      _newProfileImage = file;
      _newEmojiBytes = null;
    });
    await _uploadAvatar(
      bytes: await file.readAsBytes(),
      avatarType: 'photo',
    );
  }

  // Custom in-app gallery (photo_manager): photos, GIFs and videos
  Future<void> _openGallery() async {
    final asset = await Navigator.push<AssetEntity>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const _AvatarGalleryScreen(),
      ),
    );
    if (asset == null || !mounted) return;

    setState(() {
      _newProfileImage = null;
      _newEmojiBytes = null;
    });

    try {
      if (asset.type == AssetType.video) {
        if (asset.duration > 10) {
          _toast('Video must be 10 seconds or shorter');
          return;
        }
        final file = await asset.originFile;
        if (file == null) {
          _toast('Could not read that video');
          return;
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > 15 * 1024 * 1024) {
          _toast('Video is too large (max 15 MB)');
          return;
        }
        await _uploadAvatar(bytes: bytes, avatarType: 'video', isVideo: true);
        return;
      }

      final mime = (await asset.mimeTypeAsync) ?? '';
      final title = (asset.title ?? '').toLowerCase();
      final isGif = mime == 'image/gif' || title.endsWith('.gif');

      if (isGif) {
        // Original bytes, otherwise the animation is lost
        final bytes = await asset.originBytes;
        if (bytes == null) {
          _toast('Could not read that GIF');
          return;
        }
        if (bytes.length > 8 * 1024 * 1024) {
          _toast('GIF is too large (max 8 MB)');
          return;
        }
        await _uploadAvatar(bytes: bytes, avatarType: 'gif');
      } else {
        final thumb = await asset.thumbnailDataWithSize(
          const ThumbnailSize(512, 512),
          quality: 85,
        );
        if (thumb == null) {
          _toast('Could not read that photo');
          return;
        }
        if (mounted) setState(() => _newEmojiBytes = thumb); // instant preview
        await _uploadAvatar(bytes: thumb, avatarType: 'photo');
      }
    } catch (e) {
      _toast('Failed to load media: $e');
    }
  }

  // =========================================================================
  // PREMIUM CUSTOM EMOJIS (Telegram-style)
  // =========================================================================
  Future<bool> _ensurePremium() async {
    if (_isPremium) return true;
    _toast('Premium emojis are a Luma Premium feature');
    if (!mounted) return false;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LumaPremiumScreen()),
    );
    await _loadUserFlags(); // refresh after returning from premium screen
    return _isPremium;
  }

  Future<List<_CustomEmoji>> _fetchCustomEmojis() async {
    if (_customEmojis != null) return _customEmojis!;
    final uploaded = <_CustomEmoji>[];
    try {
      final snap = await FirebaseFirestore.instance
          .collection('custom_emojis').orderBy('order').get();
      uploaded.addAll(snap.docs.map((d) {
        final m = d.data();
        return _CustomEmoji(id: d.id, name: (m['name'] ?? '') as String,
          url: (m['url'] ?? '') as String, pack: (m['pack'] ?? 'Uploaded Emojis') as String);
      }).where((e) => e.url.isNotEmpty));
    } catch (e) {
      debugPrint('[EMOJI STATUS] uploaded emoji fetch unavailable: $e');
    }
    final builtIn = kLumaCustomEmojiPacks.entries.expand((pack) =>
      pack.value.map((emoji) => _CustomEmoji(
        id: '${pack.key}_${emoji.hashCode}', name: emoji, url: '',
        pack: pack.key, emoji: emoji,
      ))).toList();
    _customEmojis = [...builtIn, ...uploaded];
    return _customEmojis!;
  }

  /// Returns a _CustomEmoji, the string 'remove', or null if dismissed.
  Future<Object?> _showCustomEmojiPicker(
      {required String title, bool allowRemove = false}) {
    final theme = Theme.of(context);
    return showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.65,
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.dividerColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                    if (allowRemove)
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, 'remove'),
                        child: const Text('Remove',
                            style: TextStyle(color: Colors.red)),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder<List<_CustomEmoji>>(
                  future: _fetchCustomEmojis(),
                  builder: (_, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final list = snap.data ?? [];
                    if (snap.hasError || list.isEmpty) {
                      return const Center(
                          child: Text('No premium emojis available yet'));
                    }
                    final packs = <String, List<_CustomEmoji>>{};
                    for (final e in list) {
                      packs.putIfAbsent(e.pack, () => []).add(e);
                    }
                    return ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: packs.entries.expand((entry) {
                        return [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  entry.key.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.6,
                                    color: theme.colorScheme.onSurface.withOpacity(0.55),
                                  ),
                                ),
                                if (kLumaCustomEmojiPacks.containsKey(entry.key)) ...[
                                  const SizedBox(width: 6),
                                  const VerifiedBadge(size: 13, style: 'blue'),
                                ],
                              ],
                            ),
                          ),
                          GridView.count(
                            crossAxisCount: 6,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            children: entry.value
                                .map((e) => InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () => Navigator.pop(ctx, e),
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: e.emoji != null ? Text(e.emoji!, style: const TextStyle(fontSize: 28)) : CustomEmojiView(url: e.url),
                                      ),
                                    ))
                                .toList(),
                          ),
                        ];
                      }).toList(),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _chooseVerifiedBadgeStyle() async {
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    if (!_isVerifiedAccount && !isVerified(auth.email)) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.all(16), child: Text('Verified badge style', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
        for (final entry in verifiedBadgeStyles.entries)
          ListTile(leading: VerifiedBadge(size: 22, style: entry.key), title: Text(entry.value),
            trailing: (_verifiedBadgeStyle ?? 'blue') == entry.key ? const Icon(Icons.check_circle) : null,
            onTap: () => Navigator.pop(ctx, entry.key)),
      ])),
    );
    if (selected == null) return;
    final uid = auth.user?.uid ?? auth.mockUserId;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).set({'verified_badge_style': selected}, SetOptions(merge: true));
      if (mounted) setState(() => _verifiedBadgeStyle = selected);
    } catch (e) { _toast('Could not update badge style: $e'); }
  }

  Future<void> _setEmojiStatus() async {
    if (!await _ensurePremium()) return;
    final picked = await _showCustomEmojiPicker(
      title: 'Emoji Status',
      allowRemove: _emojiStatusUrl != null,
    );
    if (picked == null) return;

    try {
      final auth = Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = auth.user?.uid ?? auth.mockUserId;
      if (userId == null) return;

      final remove = picked == 'remove';
      final choice = remove ? null : picked as _CustomEmoji;
      await FirebaseFirestore.instance.collection('users').doc(userId).set({
        'emoji_status_url': choice == null || choice.emoji != null ? FieldValue.delete() : choice.url,
        'emoji_status_text': choice?.emoji == null ? FieldValue.delete() : choice!.emoji,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (!mounted) return;
      setState(() {
        _emojiStatusUrl = choice?.emoji == null ? choice?.url : null;
        _emojiStatusText = choice?.emoji;
      });
      _toast(remove ? 'Emoji status removed' : 'Emoji status set');
    } catch (e) {
      _toast('Failed: $e');
    }
  }

  Future<void> _useCustomEmojiAsAvatar() async {
    if (!await _ensurePremium()) return;
    final picked = await _showCustomEmojiPicker(title: 'Premium emoji avatar');
    if (picked is! _CustomEmoji) return;

    try {
      setState(() => _isUploading = true);
      final res = await http.get(Uri.parse(picked.url));
      if (res.statusCode != 200) throw Exception('Download failed');
      final u = picked.url.toLowerCase().split('?').first;
      final animated = u.endsWith('.gif') || u.endsWith('.webp');
      setState(() {
        _newProfileImage = null;
        _newEmojiBytes = animated ? null : res.bodyBytes;
      });
      await _uploadAvatar(
        bytes: res.bodyBytes,
        avatarType: animated ? 'gif' : 'emoji',
      );
    } catch (e) {
      if (mounted) setState(() => _isUploading = false);
      _toast('Failed: $e');
    }
  }

  // Emoji avatar: pick emoji + background, render to PNG, upload.
  Future<void> _pickEmojiAvatar() async {
    final theme = Theme.of(context);
    String emoji = _emojiOptions.first;
    Color bg = _emojiBackgrounds.first;

    final result = await showModalBottomSheet<_EmojiChoice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Text(emoji, style: const TextStyle(fontSize: 52)),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: _emojiBackgrounds.map((c) {
                      final selected = c == bg;
                      return GestureDetector(
                        onTap: () => setSheet(() => bg = c),
                        child: Container(
                          width: 32,
                          height: 32,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected
                                  ? theme.colorScheme.primary
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 220,
                  child: GridView.count(
                    crossAxisCount: 8,
                    children: _emojiOptions.map((e) {
                      return InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => setSheet(() => emoji = e),
                        child: Center(
                          child:
                              Text(e, style: const TextStyle(fontSize: 26)),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () =>
                        Navigator.pop(ctx, _EmojiChoice(emoji, bg)),
                    child: Text(AppLocalizations.get('save')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (result == null) return;
    final bytes = await _renderEmoji(result.emoji, result.background);
    setState(() {
      _newEmojiBytes = bytes;
      _newProfileImage = null;
    });
    await _uploadAvatar(bytes: bytes, avatarType: 'emoji');
  }

  Future<Uint8List> _renderEmoji(String emoji, Color bg) async {
    const s = 512.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(const Rect.fromLTWH(0, 0, s, s), Paint()..color = bg);
    final tp = TextPainter(
      text: TextSpan(text: emoji, style: const TextStyle(fontSize: 300)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((s - tp.width) / 2, (s - tp.height) / 2));
    final img = await recorder.endRecording().toImage(512, 512);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  // =========================================================================
  // AVATAR: one upload path for photo / emoji / gif / video
  // =========================================================================
  Future<void> _uploadAvatar({
    required Uint8List bytes,
    required String avatarType,
    bool isVideo = false,
  }) async {
    if ((avatarType == 'gif' || isVideo) && !_isPremium) {
      _toast('Animated profile photos and videos require Luma Premium');
      return;
    }
    setState(() => _isUploading = true);
    try {
      final authProvider =
          Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = authProvider.user?.uid ?? authProvider.mockUserId;
      if (userId == null) {
        if (mounted) setState(() => _isUploading = false);
        return;
      }

      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();
      final currentAvatarUrl = userDoc.data()?['avatar_url'] as String?;
      if (currentAvatarUrl != null && currentAvatarUrl.isNotEmpty) {
        try {
          await CloudinaryService.deleteFile(currentAvatarUrl);
        } catch (_) {}
      }

      final resource = isVideo ? 'video' : 'image';
      final ext = {
        'photo': 'jpg',
        'emoji': 'png',
        'gif': 'gif',
        'video': 'mp4',
      }[avatarType]!;
      final stamp = DateTime.now().millisecondsSinceEpoch;

      final uri = Uri.parse(
        'https://api.cloudinary.com/v1_1/$_cloudName/$resource/upload',
      );
      final request = http.MultipartRequest('POST', uri)
        ..fields['upload_preset'] = _uploadPreset
        ..fields['public_id'] = 'luma_profiles/$userId/profile_$stamp'
        ..files.add(http.MultipartFile.fromBytes('file', bytes,
            filename: 'profile_$stamp.$ext'));

      final response = await request.send();
      final responseData = await response.stream.bytesToString();
      final jsonData = jsonDecode(responseData);

      if (response.statusCode != 200) {
        throw Exception(
            'Cloudinary error: ${jsonData['error']?['message'] ?? responseData}');
      }

      var publicUrl = jsonData['secure_url'] as String;
      if (isVideo && !_isVideoUrl(publicUrl)) publicUrl = '$publicUrl.mp4';

      await FirebaseFirestore.instance.collection('users').doc(userId).set({
        'avatar_url': publicUrl,
        'avatar_type': avatarType,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await authProvider.updateProfile(photoUrl: publicUrl);

      if (!mounted) return;
      setState(() => _isUploading = false);
      _toast('${AppLocalizations.get('avatar')} updated!');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _newProfileImage = null;
        _newEmojiBytes = null;
      });
      debugPrint('Avatar upload error: $e');
      _toast('Failed to upload: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    LumaToast.info(context, msg);
  }

  Future<void> _enterPictureInPicture() async {
    try {
      const channel = MethodChannel('com.lumachat.app/pip');
      await channel.invokeMethod<bool>('enterPictureInPicture');
    } on PlatformException catch (e) {
      if (mounted) LumaToast.warning(context, e.message ?? 'Floating window is not supported on this device');
    } catch (_) {
      if (mounted) LumaToast.warning(context, 'Floating window is available on supported Android devices');
    }
  }

  Future<void> _setGlobalChatWallpaper() async {
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    final uid = auth.user?.uid ?? auth.mockUserId;
    if (uid == null) return;
    final ref = FirebaseFirestore.instance.collection('user_settings').doc(uid);
    final current = await ref.get();
    final controller = TextEditingController(text: current.data()?['default_wallpaper']?.toString() ?? '');
    if (!mounted) return;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Wallpaper for all chats'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'Image URL, color:FF17212B or grad:FF123456,FF654321',
            helperText: 'Leave empty to remove your default wallpaper.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Remove')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    try {
      await ref.set({
        'default_wallpaper': value.isEmpty ? FieldValue.delete() : value,
        'default_wallpaper_updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) LumaToast.success(context, value.isEmpty ? 'Default wallpaper removed' : 'Default wallpaper saved for all chats');
    } catch (e) {
      if (mounted) LumaToast.error(context, 'Could not save wallpaper');
    }
  }

  // =========================================================================
  // BACKUP
  // =========================================================================
  Future<void> _backupChats() async {
    try {
      final authProvider =
          Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = authProvider.user?.uid ?? authProvider.mockUserId;
      final userEmail = authProvider.user?.email;

      if (userId == null) {
        _showBackupError('Not authenticated');
        return;
      }

      if (mounted) setState(() => _isUploading = true);

      final chatsSnapshot = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: userId)
          .get();

      final backupData = <Map<String, dynamic>>[];

      for (final chatDoc in chatsSnapshot.docs) {
        final chatId = chatDoc.id;
        final messagesSnapshot = await FirebaseFirestore.instance
            .collection('chats')
            .doc(chatId)
            .collection('messages')
            .orderBy('created_at')
            .get();

        final messages = messagesSnapshot.docs.map((m) {
          final data = m.data();
          final ts = data['created_at'] ?? data['timestamp'];
          return {
            'id': m.id,
            'sender_id': data['sender_id'],
            'text': data['text'],
            'created_at':
                ts is Timestamp ? ts.toDate().toIso8601String() : null,
            'type': data['type'] ?? 'text',
            'media_url': data['media_url'],
          };
        }).toList();

        backupData.add({
          'chat_id': chatId,
          'participants': chatDoc.data()['participants'],
          'messages': messages,
        });
      }

      final jsonString = jsonEncode({
        'exported_at': DateTime.now().toIso8601String(),
        'user_id': userId,
        'chats': backupData,
      });

      final tempDir = Directory.systemTemp;
      final fileName =
          'luma_backup_${DateTime.now().millisecondsSinceEpoch}.json';
      final file = File('${tempDir.path}/$fileName');
      await file.writeAsString(jsonString);

      if (mounted) setState(() => _isUploading = false);

      final emailBody = Uri.encodeComponent(
        'Luma Chat Backup\n\n'
        'Exported: ${DateTime.now().toIso8601String()}\n'
        'Chats backed up: ${backupData.length}\n\n'
        'Please attach the backup file from:\n${file.path}\n\n'
        'To restore: Save this email and use Restore in Luma Chat settings.',
      );

      final emailSubject = Uri.encodeComponent(
          'Luma Chat Backup - ${DateTime.now().toLocal()}');
      final emailUri = Uri.parse(
          'mailto:${userEmail ?? ''}?subject=$emailSubject&body=$emailBody');

      if (await canLaunchUrl(emailUri)) {
        await launchUrl(emailUri);
      } else {
        if (!mounted) return;
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Backup Ready'),
            content: Text(
              'Chat backup saved locally.\n\nFile: ${file.path}\n\n'
              '${backupData.length} chats backed up.\n\n'
              'Please manually email this file to yourself for safekeeping.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _isUploading = false);
      _showBackupError('Backup failed: $e');
    }
  }

  void _showBackupError(String message) => _toast(message);

  void _showLanguagePicker() {
    final theme = Theme.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: theme.dividerColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    AppLocalizations.get('select_language'),
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              ...AppLocalizations.supportedLanguages.map((lang) {
                final isSelected =
                    AppLocalizations.currentLanguage == lang['code'];
                return ListTile(
                  leading: Icon(
                    isSelected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: isSelected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface.withOpacity(0.4),
                  ),
                  title: Text(
                    lang['name']!,
                    style: TextStyle(
                      color: isSelected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  onTap: () async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('app_language', lang['code']!);
                    if (!mounted) return;
                    setState(() {
                      AppLocalizations.currentLanguage = lang['code']!;
                    });
                    Navigator.pop(context);
                  },
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // LOGOUT: wipe ALL local data (never Firebase), then go to phone entry
  // =========================================================================
  Future<void> _clearLocalData() async {
    // 1. Everything in SharedPreferences (session, saved accounts, language...)
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    AppLocalizations.currentLanguage = 'en';

    // 2. Cached images
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    // 3. Temp files (backups, picked images/videos)
    try {
      final tmp = Directory.systemTemp;
      if (await tmp.exists()) {
        await for (final entity in tmp.list()) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _logOut() async {
    final authProvider = Provider.of<LumaAuthProvider>(context, listen: false);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: Theme.of(ctx).brightness == Brightness.dark
            ? const Color(0xFF1F2C34)
            : Colors.white,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.red.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.logout, color: Colors.red, size: 32),
              ),
              const SizedBox(height: 16),
              Text(
                AppLocalizations.get('log_out'),
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Are you sure you want to log out of Luma Chat? '
                'Data saved on this phone will be cleared. Your account '
                'and chats stay safe on the server.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color:
                      Theme.of(ctx).colorScheme.onSurface.withOpacity(0.6),
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: Theme.of(ctx).dividerColor),
                        ),
                      ),
                      child: Text(
                        AppLocalizations.get('cancel'),
                        style: const TextStyle(
                            color: Colors.grey, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Log Out',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true) return;

    try {
      await authProvider.signOut(); // ends the session only, deletes nothing in Firebase
      await _clearLocalData(); // wipes local storage, mock id session, caches
      if (!mounted) return;

      // Always land on the phone entry screen, clear the whole stack
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/phone_entry',
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      _toast('Failed to log out. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final authProvider = Provider.of<LumaAuthProvider>(context);
    final username = authProvider.userName ?? 'Unknown';
    final displayName = authProvider.displayName ?? username;
    final email = authProvider.email ?? '';
    final avatar = authProvider.userPhotoUrl;
    final userVerified = _isVerifiedAccount || isVerified(email);

    final currentLang = AppLocalizations.supportedLanguages.firstWhere(
      (l) => l['code'] == AppLocalizations.currentLanguage,
      orElse: () => {'code': 'en', 'name': 'English'},
    );

    final countryCode = Localizations.localeOf(context).countryCode;
    final premiumPriceText = countryCode == 'NG' ? '₦2,000/mo' : '\$4.99/mo';

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      AppLocalizations.get('settings'),
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.search), onPressed: () {}),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  // ── Profile Header ──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: _isUploading ? null : _showAvatarOptions,
                          child: Stack(
                            children: [
                              _buildAvatar(theme, avatar, _newProfileImage,
                                  _newEmojiBytes),
                              Positioned(
                                bottom: 0,
                                right: 0,
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: theme.scaffoldBackgroundColor,
                                      width: 2,
                                    ),
                                  ),
                                  child: _isUploading
                                      ? const SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.camera_alt,
                                          size: 12, color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      style:
                                          theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 17,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (userVerified) ...[
                                    const SizedBox(width: 6),
                                    VerifiedBadge(size: 14, showTooltip: false, style: _verifiedBadgeStyle),
                                  ],
                                  if ((_emojiStatusUrl != null && _emojiStatusUrl!.isNotEmpty) || (_emojiStatusText?.isNotEmpty ?? false)) ...[
                                    const SizedBox(width: 6),
                                    GestureDetector(
                                      onTap: _setEmojiStatus,
                                      child: _emojiStatusText != null ? Text(_emojiStatusText!, style: const TextStyle(fontSize: 20)) : CustomEmojiView(url: _emojiStatusUrl!, size: 20),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '@$username',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurface
                                      .withOpacity(0.55),
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                email,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurface
                                      .withOpacity(0.45),
                                  fontSize: 13,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.qr_code,
                              color:
                                  theme.colorScheme.onSurface.withOpacity(0.7)),
                          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UserQrScreen())),
                        ),
                      ],
                    ),
                  ),

                  // ── ACCOUNT ──
                  _sectionTitle(theme, AppLocalizations.get('account')),
                  if (userVerified) _tile(theme, icon: Icons.verified_rounded, title: 'Verified badge style', subtitle: verifiedBadgeStyles[_verifiedBadgeStyle ?? 'blue'] ?? 'Classic Blue', onTap: _chooseVerifiedBadgeStyle),
                  _tile(
                    theme,
                    icon: Icons.key_outlined,
                    title: AppLocalizations.get('account'),
                    subtitle: AppLocalizations.get('security_change_number'),
                    onTap: () =>
                        Navigator.pushNamed(context, '/account_settings'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.emoji_emotions_outlined,
                    title: 'Emoji Status',
                    subtitle: _isPremium
                        ? 'Show a premium emoji next to your name'
                        : 'Premium • show an emoji next to your name',
                    onTap: _setEmojiStatus,
                  ),
                  _tile(
                    theme,
                    icon: Icons.lock_outline,
                    title: AppLocalizations.get('privacy'),
                    subtitle: AppLocalizations.get('block_contacts'),
                    onTap: () =>
                        Navigator.pushNamed(context, '/privacy_settings'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.face_outlined,
                    title: AppLocalizations.get('avatar'),
                    subtitle: AppLocalizations.get('create_edit_photo'),
                    onTap: _showAvatarOptions,
                  ),
                  _tile(
                    theme,
                    icon: Icons.devices_other_rounded,
                    title: 'Devices',
                    subtitle: 'Manage linked phones and browsers',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DevicesScreen())),
                  ),

                  Divider(height: 0.5, color: theme.dividerColor),

                  // ── ACCOUNTS (switch / add, max 2) ──
                  _sectionTitle(theme, AppLocalizations.get('accounts')),
                  ..._accountTiles(theme),

                  Divider(height: 0.5, color: theme.dividerColor),

                  // ── PREFERENCES ──
                  _sectionTitle(theme, AppLocalizations.get('preferences')),
                  _tile(
                    theme,
                    icon: Icons.picture_in_picture_alt_outlined,
                    title: 'Floating window',
                    subtitle: 'Minimize Luma Chat into a small window on supported phones',
                    onTap: _enterPictureInPicture,
                  ),
                  _tile(
                    theme,
                    icon: Icons.chat_bubble_outline,
                    title: AppLocalizations.get('chats'),
                    subtitle: AppLocalizations.get('theme_wallpapers'),
                    onTap: () => Navigator.pushNamed(context, '/appearance'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.wallpaper_outlined,
                    title: 'Default chat wallpaper',
                    subtitle: 'Use one wallpaper across all your chats',
                    onTap: _setGlobalChatWallpaper,
                  ),
                  _tile(
                    theme,
                    icon: Icons.notifications_none,
                    title: AppLocalizations.get('notifications'),
                    subtitle: AppLocalizations.get('message_group_call_tones'),
                    onTap: () =>
                        Navigator.pushNamed(context, '/notifications_settings'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.storage_outlined,
                    title: AppLocalizations.get('storage_and_data'),
                    subtitle: AppLocalizations.get('network_usage'),
                    onTap: () => Navigator.pushNamed(context, '/data_storage'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.language_outlined,
                    title: AppLocalizations.get('app_language'),
                    subtitle: currentLang['name']!,
                    onTap: _showLanguagePicker,
                  ),
                  _tile(
                    theme,
                    icon: Icons.workspace_premium_outlined,
                    title: AppLocalizations.get('luma_premium'),
                    subtitle: 'Get exclusive features • $premiumPriceText',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const LumaPremiumScreen()),
                    ),
                  ),
                  _tile(
                    theme,
                    icon: Icons.backup_outlined,
                    title: 'Backup Chats',
                    subtitle: 'Export chat history to email',
                    onTap: _backupChats,
                  ),
                  _tile(
                    theme,
                    icon: Icons.restore_outlined,
                    title: 'Restore Chats',
                    subtitle: 'Import chat history from backup',
                    onTap: () =>
                        Navigator.pushNamed(context, '/restore_chats'),
                  ),

                  Divider(height: 0.5, color: theme.dividerColor),

                  ListTile(
                    leading: Icon(Icons.logout, color: theme.colorScheme.error),
                    title: Text(
                      AppLocalizations.get('log_out'),
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontWeight: FontWeight.w500,
                        fontSize: 15,
                      ),
                    ),
                    onTap: _logOut,
                  ),

                  const SizedBox(height: 32),

                  Center(
                    child: Text(
                      AppLocalizations.get('version'),
                      style: TextStyle(
                        color: theme.colorScheme.onSurface.withOpacity(0.3),
                        fontSize: 12,
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glassCard({
    required ThemeData theme,
    required Widget child,
    EdgeInsets margin = EdgeInsets.zero,
    EdgeInsets padding = const EdgeInsets.all(16),
    double borderRadius = 16,
    Color? borderColor,
    List<Color>? gradientColors,
    VoidCallback? onTap,
  }) {
    final card = Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor ?? theme.dividerColor.withOpacity(0.4),
        ),
        gradient: LinearGradient(
          colors: gradientColors ??
              [
                theme.colorScheme.surface.withOpacity(0.85),
                theme.colorScheme.surface.withOpacity(0.55),
              ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );

    if (onTap == null) return card;
    return InkWell(
      borderRadius: BorderRadius.circular(borderRadius),
      onTap: onTap,
      child: card,
    );
  }

  Widget _buildAvatar(ThemeData theme, String? avatarUrl, File? localFile,
      Uint8List? emojiBytes) {
    const size = 72.0;

    Widget placeholder() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: theme.colorScheme.primary.withOpacity(0.15),
          ),
          child:
              Icon(Icons.person, color: theme.colorScheme.primary, size: 34),
        );

    if (localFile != null) {
      return ClipOval(
        child: Image.file(localFile,
            width: size, height: size, fit: BoxFit.cover),
      );
    }

    if (emojiBytes != null) {
      return ClipOval(
        child: Image.memory(emojiBytes,
            width: size, height: size, fit: BoxFit.cover),
      );
    }

    if (avatarUrl == null || avatarUrl.isEmpty) return placeholder();

    // Video avatar: muted, looping, plays inside the circle
    if (_isVideoUrl(avatarUrl)) {
      return ClipOval(
        child: SizedBox(
          width: size,
          height: size,
          child: _VideoAvatar(url: avatarUrl, fallback: placeholder()),
        ),
      );
    }

    // Photo / emoji / GIF (Image.network animates GIFs automatically)
    return ClipOval(
      child: Image.network(
        avatarUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          return Container(
            width: size,
            height: size,
            color: theme.colorScheme.primary.withOpacity(0.15),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
        errorBuilder: (_, __, ___) => placeholder(),
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurface.withOpacity(0.55),
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Widget _tile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading:
          Icon(icon, color: theme.colorScheme.onSurface.withOpacity(0.75)),
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      subtitle: subtitle != null
          ? Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  color: theme.colorScheme.onSurface.withOpacity(0.5),
                ),
              ),
            )
          : null,
      trailing: Icon(
        Icons.chevron_right,
        color: theme.colorScheme.onSurface.withOpacity(0.35),
        size: 20,
      ),
      onTap: onTap,
    );
  }
}

class _EmojiChoice {
  final String emoji;
  final Color background;
  const _EmojiChoice(this.emoji, this.background);
}

/// Muted, looping, circle-cropped video for profile pictures.
/// Reuse this widget anywhere else you show avatars (chat list, profile…).
class _VideoAvatar extends StatefulWidget {
  final String url;
  final Widget fallback;
  const _VideoAvatar({required this.url, required this.fallback});

  @override
  State<_VideoAvatar> createState() => _VideoAvatarState();
}

class _VideoAvatarState extends State<_VideoAvatar> {
  VideoPlayerController? _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(covariant _VideoAvatar old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _controller?.dispose();
      _controller = null;
      _failed = false;
      _init();
    }
  }

  Future<void> _init() async {
    try {
      final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      await c.initialize();
      await c.setLooping(true);
      await c.setVolume(0);
      await c.play();
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() => _controller = c);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (_failed || c == null || !c.value.isInitialized) return widget.fallback;
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: c.value.size.width,
        height: c.value.size.height,
        child: VideoPlayer(c),
      ),
    );
  }
}


// ===========================================================================
// CUSTOM GALLERY (photo_manager): Photos tab + Videos tab, paginated grid
// ===========================================================================
class _AvatarGalleryScreen extends StatefulWidget {
  const _AvatarGalleryScreen();

  @override
  State<_AvatarGalleryScreen> createState() => _AvatarGalleryScreenState();
}

class _AvatarGalleryScreenState extends State<_AvatarGalleryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  bool? _granted;

  @override
  void initState() {
    super.initState();
    _requestAccess();
  }

  Future<void> _requestAccess() async {
    final ps = await PhotoManager.requestPermissionExtend();
    if (mounted) setState(() => _granted = ps.hasAccess);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose avatar'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        bottom: _granted == true
            ? TabBar(
                controller: _tabs,
                tabs: const [Tab(text: 'Photos & GIFs'), Tab(text: 'Videos')],
              )
            : null,
      ),
      body: _granted == null
          ? const Center(child: CircularProgressIndicator())
          : _granted == false
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.lock_outline, size: 40),
                        const SizedBox(height: 12),
                        const Text(
                          'Allow access to your photos and videos to pick an avatar.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: PhotoManager.openSetting,
                          child: const Text('Open settings'),
                        ),
                        TextButton(
                          onPressed: _requestAccess,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : TabBarView(
                  controller: _tabs,
                  children: const [
                    _AssetGrid(type: RequestType.image),
                    _AssetGrid(type: RequestType.video),
                  ],
                ),
    );
  }
}

class _AssetGrid extends StatefulWidget {
  final RequestType type;
  const _AssetGrid({required this.type});

  @override
  State<_AssetGrid> createState() => _AssetGridState();
}

class _AssetGridState extends State<_AssetGrid>
    with AutomaticKeepAliveClientMixin {
  static const _pageSize = 60;
  final _scroll = ScrollController();
  final List<AssetEntity> _assets = [];
  AssetPathEntity? _path;
  int _page = 0;
  bool _loading = false;
  bool _hasMore = true;
  bool _ready = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) {
        _loadMore();
      }
    });
    _init();
  }

  Future<void> _init() async {
    final paths = await PhotoManager.getAssetPathList(
      onlyAll: true,
      type: widget.type,
    );
    if (paths.isEmpty) {
      if (mounted) setState(() {
        _hasMore = false;
        _ready = true;
      });
      return;
    }
    _path = paths.first;
    await _loadMore();
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore || _path == null) return;
    _loading = true;
    final list = await _path!.getAssetListPaged(page: _page, size: _pageSize);
    if (list.length < _pageSize) _hasMore = false;
    _page++;
    if (mounted) setState(() => _assets.addAll(list));
    _loading = false;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_ready) return const Center(child: CircularProgressIndicator());
    if (_assets.isEmpty) {
      return Center(
        child: Text(widget.type == RequestType.video
            ? 'No videos found'
            : 'No photos found'),
      );
    }
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount: _assets.length,
      itemBuilder: (_, i) => _AssetTile(
        key: ValueKey(_assets[i].id),
        asset: _assets[i],
        onTap: () => Navigator.pop(context, _assets[i]),
      ),
    );
  }
}

class _AssetTile extends StatefulWidget {
  final AssetEntity asset;
  final VoidCallback onTap;
  const _AssetTile({super.key, required this.asset, required this.onTap});

  @override
  State<_AssetTile> createState() => _AssetTileState();
}

class _AssetTileState extends State<_AssetTile> {
  late final Future<Uint8List?> _thumb =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize.square(250));

  String _fmt(int seconds) {
    final m = seconds ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;
    final tooLong = isVideo && widget.asset.duration > 10;
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: _thumb,
            builder: (_, snap) {
              if (snap.data == null) {
                return Container(color: Colors.grey.withOpacity(0.2));
              }
              return Image.memory(snap.data!, fit: BoxFit.cover);
            },
          ),
          if (tooLong) Container(color: Colors.black.withOpacity(0.5)),
          if (isVideo)
            Positioned(
              right: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  _fmt(widget.asset.duration),
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ),
        ],
      ),
    );
  }
}


class _CustomEmoji {
  final String id;
  final String name;
  final String url;
  final String pack;
  const _CustomEmoji(
      {required this.id,
      required this.name,
      required this.url,
      required this.pack,
      this.emoji});
  final String? emoji;
}

/// Renders a premium custom emoji. GIF / animated WebP / PNG all work and
/// animate automatically. Reuse this in chat bubbles, names, bios, etc.
class CustomEmojiView extends StatelessWidget {
  final String url;
  final double size;
  const CustomEmojiView({super.key, required this.url, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Image.network(
      url,
      width: size,
      height: size,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => SizedBox(
        width: size,
        height: size,
        child: const Icon(Icons.broken_image_outlined, size: 16),
      ),
    );
  }
}
