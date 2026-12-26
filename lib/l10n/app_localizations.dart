import 'package:flutter/material.dart';

/// App-wide localization helper. Usage: `S.of(context).key`
/// Auto-detects device language (English / Spanish).
class S {
  final Locale locale;
  S(this.locale);

  static S of(BuildContext context) {
    return Localizations.of<S>(context, S) ?? S(const Locale('en'));
  }

  static const LocalizationsDelegate<S> delegate = _SDelegate();

  bool get _es => locale.languageCode == 'es';

  /// Public locale check for the few places that pick UNITS (meters vs
  /// feet) rather than words.
  bool get isSpanish => _es;

  // ── General / Shared ──────────────────────────────────────────────────────
  String get appName => 'Cruise';
  String get continueButton => _es ? 'Continuar' : 'Continue';
  String get next => _es ? 'Siguiente' : 'Next';
  String get skip => _es ? 'Omitir' : 'Skip';

  // ── Force update (dispatch-controlled store gate) ──
  String get updateRequiredTitle =>
      _es ? 'Actualización requerida' : 'Update required';
  String get updateRequiredBody => _es
      ? 'Trabajamos duro mejorando la app. ¡Una actualización de la app CRUISE IN RIDE ya está disponible!'
      : "We've been hard at work improving the app! An update to the CRUISE IN RIDE App is available now.";
  String get updateNowButton => _es ? 'Actualizar' : 'Update';

  // ── Maintenance kill page (dispatch-controlled) ──
  String get maintenanceTitle =>
      _es ? 'Algo salió mal' : 'Something went wrong';
  String get maintenanceBody => _es
      ? 'Inténtalo de nuevo o contacta soporte si el problema continúa.'
      : 'Please try again or contact support if you continue to have issues.';
  String get maintenanceRetry => _es ? 'Reintentar' : 'Try again';

  // ── Driver waitlist ──
  String get waitlistTitle =>
      _es ? 'Estás en lista de espera' : "You're on the waitlist!";
  // Verbatim mock copy (2026-10-13) — the blank line is part of the mock.
  String get waitlistBody => _es
      ? 'Tu cuenta está actualmente en revisión. Nuestro equipo está trabajando para completar tu verificación.\n\nTe notificaremos en cuanto tu cuenta sea aprobada.'
      : "Your account is currently under review. Our team is working to complete your verification.\n\nWe'll notify you as soon as your account is approved.";
  String get waitlistRejectedTitle =>
      _es ? 'Solicitud no aprobada' : 'Application not approved';
  String get waitlistSupport => _es ? 'Soporte' : 'Support';
  String get waitlistExitHint => _es ? 'Salir' : 'Exit';
  String get navIntroTitle => _es
      ? 'Navega a donde quieras con Cruise'
      : 'Navigate anywhere with Cruise';
  String get navIntroDirectionsTitle =>
      _es ? 'Direcciones dentro de la app' : 'Get directions right in the app';
  String get navIntroDirectionsBody => _es
      ? 'Sigue cada giro paso a paso sin salir de Cruise.'
      : 'Follow turn-by-turn guidance without leaving Cruise.';
  String get navIntroRideTitle =>
      _es ? 'No pierdas ningún viaje' : 'Never miss a ride';
  String get navIntroRideBody => _es
      ? 'Actualizaciones y avisos en tiempo real para llegar siempre a tiempo.'
      : 'Real-time updates and notifications to keep you on track.';
  String get navIntroInsightsTitle =>
      _es ? 'Datos en vivo para el driver' : 'See live driver insights';
  String get navIntroInsightsBody => _es
      ? 'Tráfico, cambios de ruta y condiciones en tiempo real.'
      : 'Traffic, route changes, and conditions in real time.';
  String get navIntroStart => _es ? 'Empezar' : 'Get started';
  String get cancel => _es ? 'Cancelar' : 'Cancel';
  String get delete => _es ? 'Eliminar' : 'Delete';
  String get save => _es ? 'Guardar' : 'Save';
  String get confirm => _es ? 'Confirmar' : 'Confirm';
  String get apply => _es ? 'Aplicar' : 'Apply';
  String get send => _es ? 'Enviar' : 'Send';
  String get loading => _es ? 'Cargando...' : 'Loading...';
  String get gotIt => _es ? 'Entendido' : 'Got it';

  // ── Municipal zone gate (driver connect) ──
  String get zoneOutsideTitle =>
      _es ? 'Fuera del área de servicio' : 'Outside the service area';
  // Zona apagada por dispatch (2026-10-17 owner spec: una zona apagada en
  // el panel no deja conectarse a sus drivers).
  String get zoneDisabledTitle =>
      _es ? 'Zona desactivada por ahora' : 'Zone paused for now';
  String get zoneDisabledBody => _es
      ? 'Tu zona está desactivada temporalmente. Te avisaremos cuando se reactive — no puedes conectarte mientras tanto.'
      : 'Your zone is temporarily paused. We will let you know when it is back — you cannot go online meanwhile.';
  // State-aware (2026-10-14 user report: an Alabama driver read "South
  // Florida" — the zones now live in more than one state). [state] is the
  // ZoneService.stateOfPoint code ('FL'/'AL'/null).
  String zoneOutsideBody(String? state) {
    if (state == 'AL') {
      return _es
          ? 'Por ahora Cruise conecta dentro de las zonas habilitadas de Alabama.'
          : 'Cruise currently connects inside the enabled zones of Alabama.';
    }
    if (state == 'FL') {
      return _es
          ? 'Por ahora Cruise conecta dentro de las zonas habilitadas del sur de Florida.'
          : 'Cruise currently connects inside the enabled cities of South Florida.';
    }
    return _es
        ? 'Por ahora Cruise conecta dentro de las zonas habilitadas de tu estado.'
        : 'Cruise currently connects inside the enabled zones of your state.';
  }

  String get zoneSelectHint => _es
      ? 'Selecciona tu zona en el mapa para conectarte'
      : 'Select your zone on the map to go online';
  String get zoneSelectAction => _es ? 'Selecciona zona' : 'Select zone';
  String get zoneBusy => _es ? 'Ocupado' : 'Busy';
  String get zoneVeryBusy => _es ? 'Muy ocupado' : 'Very busy';
  String get done => _es ? 'Listo' : 'Done';
  String get back => _es ? 'Atrás' : 'Back';
  String get error => _es ? 'Error' : 'Error';
  String get success => _es ? 'Éxito' : 'Success';
  String get yes => _es ? 'Sí' : 'Yes';
  String get no => _es ? 'No' : 'No';
  String get ok => 'OK';
  String get noCameraAvailable => _es
      ? 'No hay cámara disponible en este dispositivo'
      : 'No camera available on this device';
  String get retry => _es ? 'Reintentar' : 'Retry';
  String get close => _es ? 'Cerrar' : 'Close';

  // ── Welcome / Splash ──────────────────────────────────────────────────────
  String get welcomeHeadline =>
      _es ? 'Déjanos\nllevarte' : "Let's Get\nYou There";
  String get welcomeSubheadline => _es
      ? 'Viajes premium al alcance de tu mano.'
      : 'Premium Rides At Your Fingertips.';
  String get getStarted => _es ? 'Comenzar' : 'Get started';

  // ── Login ─────────────────────────────────────────────────────────────────
  String get welcomeBack => _es ? 'Bienvenido de vuelta' : 'Welcome back';
  String get signInSubtitle => _es
      ? 'Inicia sesión con tu correo o número de teléfono.'
      : 'Sign in with your email or phone number.';
  String get emailOrPhone =>
      _es ? 'Correo electrónico o teléfono' : 'Email or phone';
  String get invalidEmail => _es
      ? 'Por favor introduce una dirección de correo válida'
      : 'Please enter a valid email address';
  String get invalidPhone => _es
      ? 'Introduce un número de teléfono válido de 10 dígitos'
      : 'Enter a valid 10-digit US phone number';
  String get accountExists => _es ? 'La cuenta ya existe' : 'Account Exists';
  String get signInTitle =>
      _es ? 'Inicia sesión en Cruise' : 'Sign in to Cruise';
  String get password => _es ? 'Contraseña' : 'Password';
  String get forgotPassword =>
      _es ? '¿Olvidaste tu contraseña?' : 'Forgot password?';
  String get signIn => _es ? 'Iniciar sesión' : 'Sign in';
  String get biometricFailed => _es
      ? 'La autenticación biométrica falló'
      : 'Biometric authentication failed';
  String get sessionExpired => _es
      ? 'Tu sesión expiró. Por favor inicia sesión con tu contraseña.'
      : 'Session expired. Please sign in with your password.';
  String get verifyYourCode => _es ? 'Verifica tu código' : 'Verify your code';
  String get sixDigitCode => _es ? 'Código de 6 dígitos' : '6-digit code';
  String get verify => _es ? 'Verificar' : 'Verify';
  String get invalidCode => _es ? 'Código inválido' : 'Invalid code';
  // ── "Problems receiving the code?" sheet (verify code screen) ──
  String get problemsReceivingCode => _es
      ? '¿Problemas para recibir el código?'
      : 'Problems receiving the code?';
  String get resendVerificationCode =>
      _es ? 'Reenviar código de verificación' : 'Resend verification code';
  String resendCodeTo(String target) => _es ? 'al $target' : 'to $target';
  String get bulletPhoneCorrect => _es
      ? 'Asegúrate de que tu número de teléfono sea correcto'
      : 'Make sure your phone number is correct';
  String get bulletCheckInternet =>
      _es ? 'Revisa tu conexión a internet' : 'Check your internet connection';
  String get bulletRecentCode =>
      _es ? 'Ingresa el código más reciente' : 'Enter the most recent code';
  String get textMe => _es ? 'Envíame un texto' : 'Text me';
  String get callMe => _es ? 'Llámame' : 'Call me';
  String get codeSentByText =>
      _es ? 'Código enviado por texto' : 'Code sent by text';
  String get wellCallYouWithCode =>
      _es ? 'Te llamaremos con el código' : "We'll call you with the code";
  String get driverAccountError => _es
      ? 'Esta cuenta está registrada como conductor. Por favor usa la opción de conductor.'
      : 'This account is registered as a driver. Please use Driver login.';
  String get riderAccountError => _es
      ? 'Esta cuenta está registrada como pasajero. Por favor usa la opción de pasajero.'
      : 'This account is registered as a rider. Please use Rider login.';

  // ── Create Password ───────────────────────────────────────────────────────
  String get createPassword =>
      _es ? 'Crea una contraseña' : 'Create a password';
  String get passwordRequirements => _es
      ? 'Debe incluir 8+ caracteres, 1 número, 1 mayúscula y 1 carácter especial.'
      : 'Must include 8+ chars, 1 number, 1 uppercase & 1 special character.';
  String get confirmPassword =>
      _es ? 'Confirma tu contraseña' : 'Confirm password';
  String get atLeast8Chars =>
      _es ? 'Al menos 8 caracteres' : 'At least 8 characters';
  String get containsNumber => _es ? 'Contiene un número' : 'Contains a number';
  String get anUppercase => _es ? 'Una letra mayúscula' : 'An uppercase letter';
  String get aSpecialChar => _es
      ? 'Un carácter especial (!@#\$ etc.)'
      : "A special character (!@#\$'s etc.)";
  String get passwordsMatch =>
      _es ? 'Las contraseñas coinciden' : 'Passwords match';
  String get passwordTooShort => _es
      ? 'La contraseña debe tener al menos 8 caracteres'
      : 'Password must be at least 8 characters';
  String get passwordNeedsNumber => _es
      ? 'La contraseña debe contener al menos 1 número'
      : 'Password must contain at least 1 number';
  String get passwordNeedsUppercase => _es
      ? 'La contraseña debe contener al menos 1 letra mayúscula'
      : 'Password must contain at least 1 uppercase letter';
  String get passwordNeedsSpecial => _es
      ? 'La contraseña debe contener al menos 1 carácter especial'
      : 'Password must contain at least 1 special character';
  String get passwordsMismatch =>
      _es ? 'Las contraseñas no coinciden' : 'Passwords do not match';
  String get passwordNotFound => _es
      ? 'Contraseña no encontrada. Por favor regresa y crea una contraseña.'
      : 'Password not found. Please go back and create a password.';

  // ── Name Screen ───────────────────────────────────────────────────────────
  String get whatsYourName => _es ? '¿Cuál es tu nombre?' : "What's your name?";
  String get driversWillSeeFirstName => _es
      ? 'Los conductores solo verán tu primer nombre'
      : 'Drivers will only see your first name';
  String get firstName => _es ? 'Nombre' : 'First Name';
  String get lastName => _es ? 'Apellido' : 'Last Name';
  String get alreadyHaveAccount =>
      _es ? '¿Ya tienes una cuenta?' : 'Already have an account?';
  String get verifyingTerms =>
      _es ? 'Verificando términos…' : 'Verifying terms…';

  // ── Driver Email Screen (onboarding) ─────────────────────────────────────
  String greatToMeetYou(String firstName) => _es
      ? 'Un gusto conocerte, $firstName. ¿Nos compartes tu correo?'
      : 'Great to meet you, $firstName. Mind sharing your email?';
  String get emailReceiptsSubtitle => _es
      ? 'Los recibos de viaje y las actualizaciones de la cuenta necesitan llegar a algún lado.'
      : 'Ride receipts and account updates need to get sent somewhere.';
  String get enterValidEmailAddress => _es
      ? 'Ingresa un correo electrónico válido'
      : 'Enter a valid email address';
  String get emailAlreadyInUse =>
      _es ? 'Ese correo ya está en uso' : 'That email is already in use';

  // ── Driver Onboarding Phase 2 (drive city + about you) ───────────────────
  String get whereDoYouPlanToDrive =>
      _es ? '¿Dónde planeas conducir?' : 'Where do you plan to drive?';
  String get onboardingBasedOnCity => _es
      ? 'Tu proceso de registro se basará en los requisitos del lugar donde planeas conducir.'
      : 'Your onboarding will be based on the requirements of where you plan to drive.';
  String get yourCity => _es ? 'Tu ciudad' : 'Your city';
  String get selectYourCity => _es ? 'Elige tu ciudad' : 'Select your city';
  String get searchCityHint => _es ? 'Busca tu ciudad' : 'Search your city';
  String get noCitiesFound => _es ? 'Sin resultados' : 'No results';
  String get tellUsAboutYourself =>
      _es ? 'Cuéntanos sobre ti' : 'Tell us about yourself';
  String get whyDriveWithCruise => _es
      ? '¿Por qué quieres conducir con Cruise? (marca todas las que apliquen)'
      : 'Why do you want to drive with Cruise? (check all that apply)';
  String get reasonSupplementIncome =>
      _es ? 'Complementar mis ingresos' : 'To supplement my income';
  String get reasonSavingMoney => _es
      ? 'Ahorrar dinero para algo específico'
      : 'Saving money for something specific';
  String get reasonGetOutMeetPeople => _es
      ? 'Salir de casa y conocer gente nueva'
      : 'To get out of the house and meet new people';
  String get reasonTempUnemployed =>
      _es ? 'Estoy temporalmente desempleado' : 'I am temporarily unemployed';
  String get reasonWorksForMyLife => _es
      ? 'Conducir funciona para mi vida en este momento'
      : 'Driving works for my life right now';
  String get reasonCantPhysicalWork => _es
      ? 'No puedo hacer físicamente la mayoría de los otros trabajos'
      : "I can't physically do most other work";
  String get reasonNoOtherJob =>
      _es ? 'No he encontrado otro trabajo' : 'I have not found another job';
  String get hoursPerWeekQuestion => _es
      ? '¿Cuántas horas a la semana quieres conducir?'
      : 'How many hours are you looking to drive each week?';
  String get hoursFewerThan5 => _es ? 'Menos de 5' : 'Fewer than 5';
  String get priorExperienceQuestion => _es
      ? '¿Tienes experiencia previa conduciendo? (marca todas las que apliquen)'
      : 'Have you had prior experience driving before? (check all that apply)';
  String get expNoPrior =>
      _es ? 'Sin experiencia previa' : 'No prior experience';
  String get expCurrentRideshare => _es
      ? 'Actualmente conduzco con otras apps de rideshare'
      : 'I am currently driving with other rideshare apps';
  String get expPastRideshare => _es
      ? 'He conducido con apps de rideshare antes'
      : 'I have driven with rideshare apps before';
  String get expDelivery => _es
      ? 'He conducido con apps de entrega antes'
      : 'I have driven with delivery apps before';
  String get expProfessional => _es
      ? 'He conducido profesionalmente (limo, livery, taxi, camiones)'
      : 'I have driven professionally (limo, livery, taxi, trucking)';
  String get incomeRoleQuestion => _es
      ? '¿Cómo describirías el dinero que ganarás conduciendo rideshare?'
      : 'How would you describe the money that you will earn from driving rideshare?';
  String get incomeOnlySource =>
      _es ? 'Es mi única fuente de ingresos' : 'It is my only source of income';
  String get incomePrimarySource => _es
      ? 'Es mi fuente principal de ingresos'
      : 'It is my primary source of income';
  String get incomeSupplements => _es
      ? 'Complementa mis ingresos principales'
      : 'It supplements my primary income';
  String get incomeDontNeed => _es
      ? 'No necesito realmente el dinero, tengo otras razones'
      : "I don't really need the money, I have other reasons";

  // ── Email Collect Screen ──────────────────────────────────────────────────
  String greetSharePhone(String name) => _es
      ? 'Encantado de conocerte, $name.\n¿Nos compartirías tu número de teléfono?'
      : 'Great to meet you, $name.\nMind sharing your phone number?';
  String greetShareEmail(String name) => _es
      ? 'Encantado de conocerte, $name.\n¿Nos compartirías tu correo electrónico?'
      : 'Great to meet you, $name.\nMind sharing your email?';
  String get needPhoneSubtitle => _es
      ? 'Necesitamos un número para contactarte sobre tus viajes.'
      : 'We need a number to reach you about your rides.';
  String get needEmailSubtitle => _es
      ? 'Los recibos de viajes y actualizaciones de cuenta necesitan un destino.'
      : 'Ride receipts and account updates need to get sent somewhere.';
  String get phoneNumber => _es ? 'Número de teléfono' : 'Phone number';
  String get email => _es ? 'Correo electrónico' : 'Email';
  String get invalidPhoneError => _es
      ? 'Por favor introduce un número de teléfono válido'
      : 'Please enter a valid phone number';
  String get invalidEmailError => _es
      ? 'Por favor introduce una dirección de correo válida'
      : 'Please enter a valid email address';

  // ── Profile Photo ─────────────────────────────────────────────────────────
  String get readyCloseUp =>
      _es ? 'Prepárate para tu\nprimer plano' : 'Get ready for your\nclose-up';
  String get addPhotoSubtitle => _es
      ? 'Añade una foto para que los conductores te reconozcan'
      : 'Add a photo so drivers recognize you';
  String get takePhoto => _es ? 'Tomar Foto' : 'Take Photo';
  String get useYourCamera => _es ? 'Usa tu cámara' : 'Use your camera';
  String get selectFromPhotos =>
      _es ? 'Selecciona de tus fotos' : 'Select from photos';
  String get chooseFromGallery =>
      _es ? 'Seleccionar de la Galería' : 'Choose from Gallery';
  // Documents as PDF (2026-10-30: drivers could only send photos).
  String get uploadPdf => _es ? 'Subir PDF' : 'Upload PDF';
  String get uploadPdfHint =>
      _es ? 'Póliza o documento en PDF' : 'Policy or document as PDF';
  String get pdfReady => _es ? 'Documento PDF listo' : 'PDF document ready';
  String get pdfTooLarge => _es
      ? 'El PDF pesa más de 10 MB. Envía uno más liviano.'
      : 'The PDF is larger than 10 MB. Send a smaller one.';

  // ── Profile Review ────────────────────────────────────────────────────────
  String get everythingLookGood =>
      _es ? '¿Todo se ve bien\nhasta ahora?' : 'Everything look good\nso far?';
  String get reviewInfoSubtitle => _es
      ? "Asegúrate de que tu información sea correcta — aún estás\na tiempo de añadir una foto."
      : "Make sure your info is correct - it's not too late\nto add a photo.";
  String get selectGenderHint =>
      _es ? 'Selecciona tu género*' : 'Select your gender*';
  String get genderPrivacyNote => _es
      ? 'Usamos esta información de acuerdo con nuestra Política de Privacidad, incluyendo para personalizar tu experiencia con Cruise.'
      : 'We use this information in accordance with our Privacy Policy, including to personalize your experience with Cruise.';
  String get saveProfile => _es ? 'Guardar perfil' : 'Save profile';
  String get passwordMinSix => _es
      ? 'La contraseña debe tener al menos 6 caracteres'
      : 'Password must be at least 6 characters';
  String get accountExistsDiffCreds => _es
      ? 'La cuenta ya existe con diferentes credenciales. Intenta iniciar sesión.'
      : 'Account already exists with different credentials. Try logging in.';
  String get registrationFailed =>
      _es ? 'Error en el registro' : 'Registration failed';

  // ── Ready to Ride ─────────────────────────────────────────────────────────
  String get readyToRide => _es
      ? 'Estás listo para viajar.\nEstaremos aquí cuando nos necesites.'
      : "You're set to ride. We're\nhere when you need us.";
  String get almostReady => _es ? 'Casi listo...' : 'Almost ready...';
  String get safetyPoint1 => _es
      ? 'Todos los conductores deben pasar verificaciones de antecedentes regulares.'
      : 'All drivers must pass regular background checks.';
  String get safetyPoint2 => _es
      ? 'Monitoreamos los viajes para detectar actividades inusuales y verificamos si notamos algo incorrecto.'
      : 'We monitor rides for unusual activity, like route deviations, and check in if we notice something wrong.';
  String get safetyPoint3 => _es
      ? 'Si te sientes inseguro, puedes conectarte discretamente con un profesional de seguridad desde tu aplicación.'
      : 'If you feel unsafe, you can discreetly connect with a security professional from your app.';
  String get takeFirstRide =>
      _es ? 'Realiza tu primer viaje' : 'Take your first ride';
  String get enableLocationTitle =>
      _es ? 'Activa tu ubicación' : 'Enable your location';
  String get enableLocationDesc => _es
      ? 'Cruise necesita acceso a tu ubicación en tiempo real para conectarte con conductores cercanos y rastrear tus viajes.'
      : 'Cruise needs access to your real-time location to connect you with nearby drivers and track your rides.';
  String get allowLocation => _es ? 'Permitir ubicación' : 'Allow location';
  String get locationAlwaysOn => _es
      ? 'Mantén la ubicación siempre activa para una mejor experiencia.'
      : 'Keep location always on for the best experience.';
  String get add => _es ? 'Agregar' : 'Add';
  String get paymentInfoSecure => _es
      ? 'Tu información de pago está encriptada y almacenada de forma segura.\nCruise nunca verá los detalles de tu tarjeta.'
      : 'Your payment information is securely encrypted and stored.\nCruise never sees your card details.';

  // ── Account Verification ──────────────────────────────────────────────────
  String get verifyAccountTitle =>
      _es ? 'Verifica tu cuenta' : 'Verify your account';
  String get verifyAccountDesc => _es
      ? 'Verifica tu cuenta para empezar a solicitar rides. Esto nos ayuda a mantener segura a nuestra comunidad.'
      : 'Verify your account to start requesting rides. This helps us keep our community safe.';
  String get verifyNow => _es ? 'Verificar ahora' : 'Verify now';
  String get accountPendingTitle =>
      _es ? 'Verificación pendiente' : 'Verification pending';
  String get accountPendingDesc => _es
      ? 'Tu cuenta está siendo revisada. Te notificaremos cuando esté aprobada.'
      : 'Your account is being reviewed. We\'ll notify you when it\'s approved.';
  String get accountApproved => _es ? '¡Cuenta aprobada!' : 'Account approved!';
  String get accountApprovedDesc => _es
      ? '¡Tu cuenta ha sido verificada! Ya puedes solicitar rides.'
      : 'Your account has been verified! You can now request rides.';

  // ── Home Screen ───────────────────────────────────────────────────────────
  String get whereToQuestion => _es ? '¿A dónde?' : 'Where to?';
  String get pickup => _es ? 'Recogida' : 'Pickup';
  String get dropoff => _es ? 'Destino' : 'Dropoff';
  String get currentLocation => _es ? 'Ubicación actual' : 'Current location';
  String get liveLocation => _es ? 'Ubicación en vivo' : 'Live Location';
  String get welcomeGift => _es ? '¡Regalo de Bienvenida!' : 'Welcome Gift!';
  String get welcomePromoDesc => _es
      ? 'Como bienvenida a Cruise, ¡disfruta un 10% de descuento en tu primer viaje!'
      : 'As a welcome to Cruise, enjoy 10% off your first ride!';
  String get applyAndRide => _es ? 'Aplicar y Viajar' : 'Apply & Ride';
  String get promoLocked => _es ? 'Promo Bloqueada' : 'Promo Locked';
  String promoUnlockMsg(int n) => _es
      ? 'Completa $n viaje(s) más para desbloquear una recompensa.'
      : 'Complete $n more ride(s) to unlock a reward.';
  String get locationDisabled => _es
      ? 'Servicios de ubicación deshabilitados'
      : 'Location services disabled';
  String get locationDenied =>
      _es ? 'Permiso de ubicación denegado' : 'Location permission denied';
  String get locationDeniedForever => _es
      ? 'Permiso de ubicación denegado permanentemente'
      : 'Location permission permanently denied';
  String get unableToGetLocation =>
      _es ? 'No se pudo obtener la ubicación' : 'Unable to get location';
  String get chooseYourRide => _es ? 'Elige tu viaje' : 'Choose your ride';
  String get airport => _es ? 'Aeropuerto' : 'Airport';
  String get insured => _es ? 'Asegurado' : 'Insured';
  String get cash => _es ? 'Efectivo' : 'Cash';
  String get searchingForDriver =>
      _es ? 'Buscando conductor...' : 'Searching for driver...';
  String get rideRequested => _es ? 'Viaje solicitado' : 'Ride requested';
  String get cancelRide => _es ? 'Cancelar viaje' : 'Cancel ride';
  String get noDriversAvailable => _es
      ? 'No hay conductores disponibles en este momento'
      : 'No drivers available right now';
  String get scheduleRide => _es ? 'Programar viaje' : 'Schedule ride';

  // ── Account ───────────────────────────────────────────────────────────────
  String get yourAccount => _es ? 'Tu Cuenta' : 'Your Account';
  String get savedAddresses =>
      _es ? 'Direcciones Guardadas' : 'Saved Addresses';
  String get home => _es ? 'Inicio' : 'Home';
  String get work => _es ? 'Trabajo' : 'Work';
  String get editProfile => _es ? 'Editar Perfil' : 'Edit Profile';
  String get paymentMethods => _es ? 'Métodos de Pago' : 'Payment Methods';
  String get wallet => _es ? 'Billetera' : 'Wallet';
  String get rideHistory => _es ? 'Historial de Viajes' : 'Ride History';
  String get notifications => _es ? 'Notificaciones' : 'Notifications';
  String get privacy => _es ? 'Privacidad' : 'Privacy';
  String get safety => _es ? 'Seguridad' : 'Safety';
  String get help => _es ? 'Ayuda' : 'Help';
  String get helpAndSafety => _es ? 'Ayuda y Seguridad' : 'Help & Safety';
  String get helpCenter => _es ? 'Centro de ayuda' : 'Help Center';
  String get helpCenterDesc => _es
      ? 'Preguntas frecuentes, soporte y contacto'
      : 'FAQs, support and contact';
  String get safetyCenterDesc => _es
      ? 'Herramientas de seguridad y contactos de confianza'
      : 'Safety tools and trusted contacts';
  String get accountSectionRides => _es ? 'Viajes' : 'Rides';
  String get accountSectionPayments =>
      _es ? 'Pagos y recompensas' : 'Payments & Rewards';
  String get accountSectionSupport =>
      _es ? 'Soporte y seguridad' : 'Support & Safety';
  String get accountSectionAccount => _es ? 'Cuenta' : 'Account';
  String get about => _es ? 'Acerca de' : 'About';
  String get logOut => _es ? 'Cerrar sesión' : 'Log out';
  String get logOutConfirm => _es
      ? '¿Estás seguro de que quieres cerrar sesión?'
      : 'Are you sure you want to log out?';

  // ── Notification Settings ─────────────────────────────────────────────────
  String get notificationsEnabled =>
      _es ? 'Notificaciones Habilitadas' : 'Notifications Enabled';
  String get notificationsDisabled =>
      _es ? 'Notificaciones Deshabilitadas' : 'Notifications Disabled';
  String get allNotificationsOn =>
      _es ? 'Todas las notificaciones activas' : 'All notifications are active';
  String get allNotificationsOff => _es
      ? 'Todas las notificaciones desactivadas'
      : 'All notifications are turned off';
  String get syncedWithPhone => _es
      ? 'Sincronizado con la configuración de tu teléfono'
      : 'Synced with your phone settings';
  String get enableInSettings => _es
      ? 'Habilita en la configuración del teléfono para recibir alertas'
      : 'Enable in phone settings to receive alerts';
  String get pushNotifications =>
      _es ? 'Notificaciones Push' : 'Push Notifications';
  String get rideUpdates => _es ? 'Actualizaciones de Viajes' : 'Ride Updates';
  String get rideUpdatesDesc => _es
      ? 'Notificaciones sobre el estado del viaje, llegada del conductor y finalización del viaje.'
      : 'Get notified about ride status, driver arrival, and trip completion.';
  String get promotionsOffers =>
      _es ? 'Promociones y Ofertas' : 'Promotions & Offers';
  String get promotionsDesc => _es
      ? 'Recibe ofertas especiales, descuentos y recompensas por referidos.'
      : 'Receive special deals, discounts, and referral rewards.';
  String get safetyAlerts => _es ? 'Alertas de Seguridad' : 'Safety Alerts';
  String get safetyAlertsDesc => _es
      ? 'Notificaciones importantes de seguridad durante y después de los viajes.'
      : 'Important safety notifications during and after rides.';
  String get paymentNotif => _es ? 'Pagos' : 'Payment';
  String get paymentNotifDesc => _es
      ? 'Recibos, confirmaciones de pago y actualizaciones de facturación.'
      : 'Receipts, payment confirmations, and billing updates.';
  String get soundAndVibration =>
      _es ? 'Sonido y Vibración' : 'Sound & Vibration';
  String get sounds => _es ? 'Sonidos' : 'Sounds';
  String get soundsDesc =>
      _es ? 'Reproducir sonidos de notificación.' : 'Play notification sounds.';
  String get vibration => _es ? 'Vibración' : 'Vibration';
  String get vibrationDesc =>
      _es ? 'Vibrar con las notificaciones.' : 'Vibrate on notifications.';

  // ── Privacy ───────────────────────────────────────────────────────────────
  String get dataSharing => _es ? 'Compartir Datos' : 'Data Sharing';
  String get locationSharing =>
      _es ? 'Compartir Ubicación' : 'Location Sharing';
  String get locationSharingDesc => _es
      ? 'Comparte tu ubicación con conductores durante viajes y tu ubicación aproximada con Cruise solo mientras la app está abierta.'
      : 'Share your location with drivers during rides and your approximate location with Cruise only while the app is open.';
  String get riderPresenceConsentTitle => _es
      ? 'Compartir tu ubicación aproximada'
      : 'Share your approximate location';
  String get riderPresenceConsentBody => _es
      ? 'Con tu permiso, Cruise podrá ver tu ubicación aproximada para coordinar viajes solo mientras la app esté abierta. No se comparte en segundo plano. Puedes desactivarlo en Privacidad.'
      : 'With your permission, Cruise can see your approximate location to coordinate rides only while the app is open. It is not shared in the background. You can turn this off in Privacy.';
  String get riderPresenceConsentAccept => _es ? 'Permitir' : 'Allow';
  String get riderPresenceConsentDecline => _es ? 'No, gracias' : 'No thanks';
  // Android foreground-service notification shown while the driver's
  // location is being published in the background.
  /// Payment screen: keep this method for future rides.
  String get setAsDefaultPayment =>
      _es ? 'Seleccionar como predeterminado' : 'Set as default';
  String get savedAsDefaultPayment =>
      _es ? 'Guardado como predeterminado' : 'Saved as your default';

  /// The wait shown beside the chosen vehicle, and the reason there is none.
  String get ofWait => _es ? 'de espera' : 'of wait';
  String get away => _es ? 'de camino' : 'away';

  /// Shown on the rider's live-location card before the first GPS fix.
  String get syncing => _es ? 'Sincronizando' : 'Syncing';

  String get driverLocationNotifTitle => _es
      ? 'Cruise está compartiendo tu ubicación'
      : 'Cruise is sharing your location';
  String get driverLocationNotifOnTrip => _es
      ? 'Tu pasajero puede ver dónde estás durante el viaje.'
      : 'Your passenger can see where you are during the trip.';
  String get driverLocationNotifOnline => _es
      ? 'Estás en línea y recibiendo viajes.'
      : "You're online and receiving ride requests.";

  String get usageAnalytics => _es ? 'Análisis de Uso' : 'Usage Analytics';
  String get usageAnalyticsDesc => _es
      ? 'Ayúdanos a mejorar la app compartiendo datos de uso anónimos.'
      : 'Help us improve the app by sharing anonymous usage data.';
  String get personalizedAds =>
      _es ? 'Anuncios Personalizados' : 'Personalized Ads';
  String get personalizedAdsDesc => _es
      ? 'Mostrar anuncios basados en tus preferencias e historial de viajes.'
      : 'Show ads based on your ride preferences and history.';
  String get yourData => _es ? 'Tus Datos' : 'Your Data';
  String get clearTripHistory =>
      _es ? 'Borrar Historial de Viajes' : 'Clear Trip History';
  String get clearTripHistoryDesc => _es
      ? 'Eliminar todos los viajes guardados de este dispositivo.'
      : 'Remove all saved trips from this device.';
  String get clearTripHistoryConfirm => _es
      ? 'Esto eliminará permanentemente todo tu historial de viajes guardado en este dispositivo.'
      : 'This will permanently delete all your saved trip history from this device.';
  String get tripHistoryCleared =>
      _es ? 'Historial de viajes borrado' : 'Trip history cleared';
  String get downloadMyData => _es ? 'Descargar Mis Datos' : 'Download My Data';
  String get downloadMyDataDesc => _es
      ? 'Solicitar una copia de todos tus datos personales.'
      : 'Request a copy of all your personal data.';
  String get downloadMyDataConfirm => _es
      ? 'Prepararemos una copia de tus datos personales y la enviaremos a tu correo registrado dentro de 48 horas.'
      : "We'll prepare a copy of your personal data and send it to your registered email address within 48 hours.";
  String get requestExport => _es ? 'Solicitar Exportación' : 'Request Export';
  String get dataExportRequested => _es
      ? 'Exportación solicitada. Recibirás un correo dentro de 48 horas.'
      : "Data export requested. You'll receive an email within 48 hours.";
  String get account => _es ? 'Cuenta' : 'Account';
  String get deleteAccount => _es ? 'Eliminar Cuenta' : 'Delete Account';
  String get deleteAccountDesc => _es
      ? 'Eliminar permanentemente tu cuenta y todos los datos asociados.'
      : 'Permanently remove your account and all associated data.';
  String get deleteAccountConfirm => _es
      ? 'Esto eliminará permanentemente tu cuenta y todos tus datos. Esta acción no se puede deshacer.'
      : 'This will permanently delete your account and all data. This action cannot be undone.';
  String get deleteAccountError => _es
      ? 'No se pudo eliminar tu cuenta. Revisa tu conexión e inténtalo de nuevo.'
      : 'Could not delete your account. Check your connection and try again.';
  String get exportDataAction => _es ? 'Exportar Datos' : 'Export Data';
  String get exportingData =>
      _es ? 'Exportando tus datos...' : 'Exporting your data...';
  String get exportDataSummary => _es
      ? 'Mira un resumen de los datos personales que guardamos sobre ti.'
      : 'View a summary of the personal data we store about you.';
  String get yourDataExport =>
      _es ? 'Tu Exportación de Datos' : 'Your Data Export';
  String get exportTripsLabel => _es ? 'Viajes' : 'Trips';
  String get exportRatingsLabel => _es ? 'Calificaciones' : 'Ratings';
  String get exportConsentLabel =>
      _es ? 'Historial de Consentimiento' : 'Consent History';
  String get joinedLabel => _es ? 'Miembro desde' : 'Joined';
  String tripsOnRecord(int count) =>
      _es ? '$count viaje(s) registrados' : '$count trip(s) on record';
  String ratingsGiven(int count) =>
      _es ? '$count calificación(es) dadas' : '$count rating(s) given';
  String consentRecords(int count) =>
      _es ? '$count registro(s) de consentimiento' : '$count consent record(s)';

  // ── Edit Profile ──────────────────────────────────────────────────────────
  String get changePhoto => _es ? 'Cambiar Foto' : 'Change Photo';
  String get saveChanges => _es ? 'Guardar Cambios' : 'Save Changes';
  String get firstNameRequired =>
      _es ? 'El nombre es requerido' : 'First name is required';
  String get phone => _es ? 'Teléfono' : 'Phone';

  // ── Safety Screen ─────────────────────────────────────────────────────────
  String get safetyTitle => _es ? 'Centro de Seguridad' : 'Safety Hub';
  String get safetySubtitle => _es
      ? 'Tu seguridad es nuestra prioridad.'
      : 'Your safety is our priority.';
  String get safetyFeatures =>
      _es ? 'Características de Seguridad' : 'Safety Features';
  String get shareMyTrip => _es ? 'Compartir mi viaje' : 'Share my trip';
  String get shareMyTripDesc => _es
      ? 'Permite que tus amigos y familia sigan tu viaje en tiempo real.'
      : 'Let friends and family follow your ride in real time.';
  String get verifyYourRide => _es ? 'Verifica tu viaje' : 'Verify your ride';
  String get verifyYourRideDesc => _es
      ? 'Confirma la identidad de tu conductor antes de subir.'
      : "Confirm your driver's identity before getting in.";
  String get trustedContacts =>
      _es ? 'Contactos de Confianza' : 'Trusted contacts';
  String get trustedContactsDesc => _es
      ? 'Elige contactos que puedan seguir tus viajes automáticamente.'
      : 'Choose contacts who can follow your trips automatically.';
  String get rideCheck => 'RideCheck';
  String get rideCheckDesc => _es
      ? 'Detectamos si tu viaje se sale de la ruta y te verificamos.'
      : 'We detect if your trip goes off route and check in on you.';
  String get safetyMinorsPolicy => _es
      ? 'Los pasajeros deben tener al menos 18 años para crear una cuenta. Los menores solo pueden viajar acompañados por un adulto que haya solicitado el viaje o que esté autorizado para acompañar al menor. No se permiten menores no acompañados.'
      : 'Riders must be at least 18 years old to create an account. Minors may ride only when accompanied by an adult who requested the ride or is otherwise authorized to accompany the minor. Unaccompanied minors are not permitted.';
  String get driverMinorsPolicy => _es
      ? 'No transportes menores no acompañados. Los menores solo pueden viajar acompañados por un adulto.'
      : 'Do not transport unaccompanied minors. Minors may ride only when accompanied by an adult.';
  String get rideCheckFullDesc => _es
      ? 'Si tu viaje se desvía de la ruta esperada o toma más tiempo de lo normal, te enviaremos una notificación para verificar que estés bien. También puedes compartir tu ubicación en tiempo real con tus contactos de confianza.'
      : 'If your trip goes off the expected route or takes longer than usual, we\'ll send you a notification to check that you\'re okay. You can also share your real-time location with your trusted contacts.';
  String get shareLocationNow =>
      _es ? 'Compartir ubicación' : 'Share location now';
  String get rideCheckShareText => _es
      ? 'Estoy en un viaje con Cruise App. Puedes verificar que estoy bien contactándome.'
      : 'I\'m on a trip with Cruise App. You can check that I\'m safe by reaching out to me.';
  String get safetyTips => _es ? 'Consejos de Seguridad' : 'Safety Tips';
  String get safetyTip1 => _es
      ? 'Siempre verifica a tu conductor y vehículo antes de entrar.'
      : 'Always verify your driver and vehicle before entering.';
  String get safetyTip2 => _es
      ? 'Comparte tu viaje con un contacto de confianza.'
      : 'Share your trip with a trusted contact.';
  String get safetyTip3 => _es
      ? 'Siéntate en el asiento trasero para mayor privacidad.'
      : 'Sit in the back seat for added personal space.';
  String get safetyTip4 => _es
      ? 'Confía en tu intuición — cancela si algo se siente mal.'
      : 'Trust your instincts — cancel if something feels wrong.';

  // ── Help Screen ───────────────────────────────────────────────────────────
  String get helpTitle => _es ? 'Ayuda' : 'Help';
  String get tripsAndFare => _es ? 'Viajes y Tarifa' : 'Trips & Fare';
  String get chargedIncorrectly =>
      _es ? 'Me cobraron incorrectamente' : 'I was charged incorrectly';
  String get lostItem => _es ? 'Perdí un artículo' : 'I lost an item';
  String get disputeCancellation =>
      _es ? 'Disputar una tarifa de cancelación' : 'Dispute a cancellation fee';
  String get tripDidntHappen =>
      _es ? 'Mi viaje no ocurrió' : "My trip didn't happen";
  String get accountAndPayment => _es ? 'Cuenta y Pago' : 'Account & Payment';
  String get changePaymentMethod =>
      _es ? 'Cambiar método de pago' : 'Change payment method';
  String get cantAccessAccount =>
      _es ? 'No puedo acceder a mi cuenta' : "I can't access my account";
  String get updateEmailPhone =>
      _es ? 'Actualizar mi correo o teléfono' : 'Update my email or phone';
  String get deleteMyAccount =>
      _es ? 'Eliminar mi cuenta' : 'Delete my account';
  String get reportSafetyIssue =>
      _es ? 'Reportar un problema de seguridad' : 'Report a safety issue';
  String get iWasInAccident =>
      _es ? 'Tuve un accidente' : 'I was in an accident';
  String get unsafeDriver => _es
      ? 'Mi conductor me hizo sentir inseguro'
      : 'My driver made me feel unsafe';
  String get usingTheApp => _es ? 'Usando la Aplicación' : 'Using the App';
  String get gpsIssues =>
      _es ? 'Problemas de GPS / ubicación' : 'GPS / location issues';
  String get notReceivingNotifications =>
      _es ? 'No recibo notificaciones' : 'Not receiving notifications';
  String get mapNotLoading => _es ? 'El mapa no carga' : 'Map not loading';

  // ── About Screen ──────────────────────────────────────────────────────────
  String versionText(String version, String build) => _es
      ? 'Versión $version (Compilación $build)'
      : 'Version $version (Build $build)';
  String get termsOfService =>
      _es ? 'Términos de Servicio' : 'Terms of Service';
  String get privacyPolicy => _es ? 'Política de Privacidad' : 'Privacy Policy';
  String get openSourceLicenses =>
      _es ? 'Licencias de Código Abierto' : 'Open Source Licenses';
  String get rateApp => _es ? 'Calificar la Aplicación' : 'Rate the App';
  String get shareCruise => _es ? 'Compartir Cruise' : 'Share Cruise';
  String get madeWithHeart =>
      _es ? 'Hecho con ❤ en Miami' : 'Made with ❤ in Miami';
  String get copyright => '@2026 Cruiseinride';
  String get thankYou =>
      _es ? '¡Gracias por tu apoyo! ⭐' : 'Thank you for your support! ⭐';

  // ── Identity Verification ─────────────────────────────────────────────────
  String get verifyIdentity =>
      _es ? 'Verifica tu Identidad' : 'Verify Your Identity';
  String get verifyIdentitySubtitle => _es
      ? 'Para garantizar la seguridad de todos los pasajeros y conductores, necesitamos verificar tu identidad.'
      : 'To ensure the safety of all riders and drivers, we need to verify your identity.';
  String get scanLicenseFront =>
      _es ? 'Escanea el frente de tu licencia' : 'Scan front of your license';
  String get scanLicenseBack =>
      _es ? 'Escanea el dorso de tu licencia' : 'Scan back of your license';
  String get startVerification =>
      _es ? 'Iniciar Verificación' : 'Start Verification';
  String get submittingVerification =>
      _es ? 'Enviando Verificación' : 'Submitting Verification';
  String get encryptingUploading => _es
      ? 'Encriptando y cargando tus documentos de forma segura...'
      : 'Encrypting and securely uploading your documents...';
  String get identityVerified =>
      _es ? '¡Identidad Verificada!' : 'Identity Verified!';
  String get youAreVerified => _es ? '¡Estás verificado!' : "You're verified!";
  String get pendingReview => _es ? 'Pendiente de Revisión' : 'Pending Review';
  String get pendingReviewDesc => _es
      ? 'Tu verificación está siendo revisada por nuestro equipo.'
      : 'Your verification is being reviewed by our team.';
  String get verificationRejected =>
      _es ? 'Verificación No Aprobada' : 'Verification Not Approved';
  String get tryAgain => _es ? 'Intentar de Nuevo' : 'Try Again';

  // ── Notifications Onboarding ──────────────────────────────────────────────
  String get notifOnboardingTitle =>
      _es ? 'Ayúdanos a mantenerte\ninformado' : 'Help us keep you\ninformed';
  String get notifOnboardingSubtitle => _es
      ? 'Permite notificaciones para obtener\nactualizaciones de viajes en tiempo real\ne información útil sobre tu cuenta'
      : 'Allow notifications to get real-time ride\nupdates and helpful information about your\naccount';
  String get allow => _es ? 'Permitir' : 'Allow';

  // ── Payment Method ────────────────────────────────────────────────────────
  String get addPaymentMethod =>
      _es ? 'Añadir Método de Pago' : 'Add Payment Method';
  String get addedPaymentMethods =>
      _es ? 'Métodos de Pago Agregados' : 'Added Payment Methods';
  String get addDebitCreditCardAction =>
      _es ? 'Agregar tarjeta de débito/crédito' : 'Add Debit/Credit Card';
  String get selectPaymentMethod =>
      _es ? 'Elige un método de pago' : 'Choose a payment method';
  String get creditDebitCard =>
      _es ? 'Tarjeta de crédito o débito' : 'Credit or debit card';

  // ── Ride History ──────────────────────────────────────────────────────────
  String get yourTrips => _es ? 'Tus Viajes' : 'Your Trips';
  String get noTripsYet => _es ? 'Sin viajes aún' : 'No trips yet';
  String get noTripsSubtitle => _es
      ? 'Tu historial de viajes aparecerá aquí'
      : 'Your ride history will appear here';

  // ── Ride Rating ───────────────────────────────────────────────────────────
  String get howWasRide => _es ? '¿Cómo fue tu viaje?' : 'How was your ride?';
  String rateExperience(String name) => _es
      ? 'Califica tu experiencia con $name'
      : 'Rate your experience with $name';
  String get addTip => _es ? 'Añadir propina' : 'Add a tip';
  String get tipGoesToDriver =>
      _es ? 'El 100% va a tu conductor' : '100% goes to your driver';
  String get noTip => _es ? 'Sin propina' : 'No tip';
  String get leaveComment =>
      _es ? 'Deja un comentario (opcional)' : 'Leave a comment (optional)';

  // ── Rider Tracking ────────────────────────────────────────────────────────
  String get driverAssigned => _es ? 'Conductor Asignado' : 'Driver Assigned';
  String driverOnWay(String driver, String color, String model) => _es
      ? '$driver está en camino en un $color $model'
      : '$driver is on the way in a $color $model';
  String get arrivingSoon => _es ? 'Llegando pronto' : 'Arriving soon';
  String get driverArrived =>
      _es ? 'El conductor ha llegado' : 'Driver has arrived';

  // ── Chat ──────────────────────────────────────────────────────────────────
  String get chat => 'Chat';
  String get typeMessage => _es ? 'Escribe un mensaje...' : 'Type a message...';
  String newMessagesFromDriver(int count) => _es
      ? '$count nuevo${count > 1 ? "s" : ""} mensaje${count > 1 ? "s" : ""} del conductor'
      : '$count new message${count > 1 ? "s" : ""} from driver';
  String get newMessageFromDriverPushTitle =>
      _es ? 'Nuevo mensaje del conductor' : 'New message from driver';

  // ── Trip Receipt ──────────────────────────────────────────────────────────
  String get tripReceipt => _es ? 'Recibo del Viaje' : 'Trip Receipt';
  String get rideCompleted => _es ? 'Viaje Completado' : 'Ride Completed';
  String get total => 'Total';
  String get sendReceipt => _es ? 'Enviar Recibo' : 'Send Receipt';
  String receiptSentTo(String email) =>
      _es ? 'Recibo enviado a $email' : 'Receipt sent to $email';
  String get noEmailError => _es
      ? 'No se encontró dirección de correo. Por favor actualiza tu perfil.'
      : 'No email address found. Please update your profile.';

  // ── Scheduled Rides ───────────────────────────────────────────────────────
  String get scheduledRides => _es ? 'Viajes Programados' : 'Scheduled Rides';
  String get cancelRideQuestion => _es ? '¿Cancelar Viaje?' : 'Cancel Ride?';
  String get cancelRideConfirm => _es
      ? '¿Estás seguro de que deseas cancelar este viaje programado?'
      : 'Are you sure you want to cancel this scheduled ride?';
  String get keep => _es ? 'Mantener' : 'Keep';
  String get rideCancelled =>
      _es ? 'Viaje cancelado exitosamente' : 'Ride canceled successfully';
  String get rideCancelledByDriver =>
      _es ? 'Viaje cancelado' : 'Ride Cancelled';
  String get driverCancelledMessage => _es
      ? 'Tu conductor ha cancelado el viaje. Por favor solicita otro viaje.'
      : 'Your driver has cancelled the ride. Please request another ride.';
  String get connectionLost => _es
      ? 'Conexión perdida — reconectando…'
      : 'Connection lost — reconnecting…';

  // ── Inbox ─────────────────────────────────────────────────────────────────
  String get inbox => _es ? 'Bandeja de Entrada' : 'Inbox';
  String get messages => _es ? 'Mensajes' : 'Messages';

  // ── Forgot Password ───────────────────────────────────────────────────────
  String get forgotPasswordTitle =>
      _es ? '¿Olvidaste tu contraseña?' : 'Forgot password?';
  String get resetPassword => _es ? 'Restablecer contraseña' : 'Reset password';
  String get forgotSubtitle => _es
      ? 'Introduce tu correo o teléfono y te enviaremos un código de 6 dígitos para restablecer tu contraseña.'
      : "Enter your email or phone and we'll send you a 6-digit code to reset your password.";
  String get resetCodeSentGeneric => _es
      ? 'Si existe una cuenta con ese correo o teléfono, el código va en camino.'
      : 'If an account exists for that email or phone, a code is on its way.';
  String get identifierNotFound => _es
      ? 'Correo o número de teléfono no encontrado'
      : 'Email or phone number not found';
  String get codeSentViaEmail => _es ? 'por correo' : 'by email';
  String get codeSentViaSms => _es ? 'por SMS' : 'by SMS';
  String get resetCodeSubtitle => _es
      ? 'Introduce el código de 6 dígitos que te enviamos y tu nueva contraseña.'
      : 'Enter the 6-digit code we sent and your new password.';
  String get sendResetLink => _es ? 'Enviar enlace' : 'Send reset link';
  String get sendCode => _es ? 'Enviar Código' : 'Send code';
  String get resendCode => _es ? 'Reenviar código' : 'Resend code';
  String get newPassword => _es ? 'Nueva contraseña' : 'New password';
  String get resetPasswordBtn =>
      _es ? 'Restablecer contraseña' : 'Reset password';
  String get resetSuccess => _es
      ? 'Contraseña restablecida exitosamente. Por favor inicia sesión.'
      : 'Password reset successfully. Please sign in.';
  String get resetLinkSent => _es
      ? 'Te enviamos un enlace para restablecer tu contraseña. Revisa tu correo electrónico.'
      : 'We sent you a password reset link. Check your email.';
  String get noAccountFound => _es
      ? 'No se encontró ninguna cuenta registrada con este correo.'
      : 'No registered account found with this email.';
  String get backToSignIn =>
      _es ? 'Volver a iniciar sesión' : 'Back to sign in';
  String get resumeOnline => _es ? 'REANUDAR' : 'RESUME';

  // ── Verify Code ───────────────────────────────────────────────────────────
  String get codeSentCheckPhone => _es
      ? 'Código enviado — revisa\ntu teléfono'
      : 'Code sent — check your\nphone';
  String get codeSentCheckEmail => _es
      ? 'Código enviado — revisa\ntu correo'
      : 'Code sent — check your\nemail';
  String codeSentTo(String dest) =>
      _es ? 'Enviamos un código a $dest' : 'We sent a code to $dest';

  // ── Promo Codes ───────────────────────────────────────────────────────────
  String get promoCodes => _es ? 'Códigos Promocionales' : 'Promo Codes';
  String get enterPromoCode =>
      _es ? 'Introduce código promocional' : 'Enter promo code';
  String get promoAlreadyAdded =>
      _es ? 'Código promocional ya añadido' : 'Promo code already added';
  String get promoInvalid => _es
      ? 'No se pudo validar el código promocional'
      : 'Could not validate promo code';

  // ── Map Picker ────────────────────────────────────────────────────────────
  String get moveMapHint => _es
      ? 'Mueve el mapa para elegir una ubicación'
      : 'Move the map to pick a location';
  String get pinnedLocation => _es ? 'Ubicación fija' : 'Pinned location';

  // ── License Scanner ───────────────────────────────────────────────────────
  String get scanFrontLicense =>
      _es ? 'Escanea el Frente de la Licencia' : 'Scan Front of License';
  String get scanBackLicense =>
      _es ? 'Escanea el Dorso de la Licencia' : 'Scan Back of License';
  String get alignLicenseHint => _es
      ? 'Alinea tu licencia dentro del marco y toca el botón para escanear'
      : 'Align your license within the frame and tap the button to scan';
  String get usePhoto => _es ? 'Usar Foto' : 'Use Photo';
  String get retake => _es ? 'Reintentar' : 'Retake';
  String get cameraPermissionRequired => _es
      ? 'Se requiere permiso de cámara para escanear tu licencia'
      : 'Camera permission is required to scan your license';

  // ── Permission Dialogs ────────────────────────────────────────────────────
  String get locationPermissionRequired =>
      _es ? 'Permiso de Ubicación Requerido' : 'Location Permission Required';
  String get locationPermissionPermanentlyDeniedMsg => _es
      ? 'El permiso de ubicación fue denegado permanentemente. Por favor habilítalo en la configuración de tu teléfono.'
      : 'Location permission is permanently denied. Please enable it in your phone settings.';
  String get locationServicesDisabledMsg => _es
      ? 'Los servicios de ubicación están desactivados. Por favor actívalos para continuar.'
      : 'Location services are disabled. Please enable them to continue.';
  String get openSettings => _es ? 'Abrir Configuración' : 'Open Settings';
  String get cameraPermissionPermanentlyDenied =>
      _es ? 'Permiso de Cámara Requerido' : 'Camera Permission Required';
  String get cameraPermissionPermanentlyDeniedMsg => _es
      ? 'El permiso de cámara fue denegado permanentemente. Por favor habilítalo en la configuración de tu teléfono.'
      : 'Camera permission is permanently denied. Please enable it in your phone settings.';
  String get locationRequiredForDriver => _es
      ? 'La ubicación es necesaria para recibir viajes y aparecer en línea.'
      : 'Location is required to receive trips and appear online.';

  // ── Driver Screens ────────────────────────────────────────────────────────
  String get personalInformation =>
      _es ? 'Información Personal' : 'Personal information';
  String get personalInfoSubtitle =>
      _es ? 'Cuéntanos un poco sobre ti' : 'Tell us a bit about yourself';
  String get dateOfBirth => _es ? 'Fecha de nacimiento' : 'Date of birth';
  // Per-field red guide shown above the box while it is still missing
  String get fieldHintFirstName =>
      _es ? 'Coloca tu nombre' : 'Enter your first name';
  String get fieldHintLastName =>
      _es ? 'Coloca tu apellido' : 'Enter your last name';
  String get fieldHintDob =>
      _es ? 'Coloca tu fecha de nacimiento' : 'Enter your date of birth';
  String get fieldHintGender =>
      _es ? 'Selecciona tu género' : 'Select your gender';
  String get fieldHintEmail =>
      _es ? 'Coloca tu correo electrónico' : 'Enter your email address';
  String get fieldHintPhone =>
      _es ? 'Coloca tu número de teléfono' : 'Enter your phone number';
  String get fieldHintPassword =>
      _es ? 'Crea una contraseña' : 'Create a password';
  String get fieldHintConfirmPassword =>
      _es ? 'Confirma tu contraseña' : 'Confirm your password';
  String get driverAgeRequirement => _es
      ? 'Debes tener al menos 25 años para conducir con Cruise.'
      : 'You must be at least 25 years old to drive with Cruise.';
  String get driverAgeTooYoung => _es
      ? 'Lo sentimos, debes tener al menos 25 años para registrarte como conductor.'
      : 'Sorry, you must be at least 25 years old to sign up as a driver.';
  String get vehicleDetails =>
      _es ? 'Detalles del Vehículo' : 'Vehicle details';
  String get vehicleInfoSubtitle => _es
      ? 'Añade información sobre tu vehículo'
      : 'Add info about your vehicle';
  String get documentsVerification =>
      _es ? 'Documentos y Verificación' : 'Documents & Verification';
  String get reviewSubmit => _es ? 'Revisar y Enviar' : 'Review & Submit';
  String get submitApplication =>
      _es ? 'Enviar solicitud' : 'Submit application';
  String get driverLicenseFront =>
      _es ? 'Licencia de Conducir — FRENTE' : "Driver's License — FRONT";
  String get driverLicenseBack =>
      _es ? 'Licencia de Conducir — DORSO' : "Driver's License — BACK";
  String get tapToScanFront => _es
      ? 'Toca para escanear el frente de tu licencia'
      : 'Tap to scan the front of your license';
  String get tapToScanBack => _es
      ? 'Toca para escanear el dorso de tu licencia'
      : 'Tap to scan the back of your license';
  String get carInsurance => _es ? 'Seguro de Auto' : 'Car Insurance';
  String get carInsuranceDesc => _es
      ? 'Tarjeta o póliza de seguro vigente'
      : 'Current insurance card or policy page';
  String get socialSecurityNumber =>
      _es ? 'Número de Seguro Social' : 'Social Security Number';
  String get emailAddress => _es ? 'Dirección de correo' : 'Email address';
  String get driverPasswordLabel => _es
      ? 'Contraseña (8+ caracteres, número, mayúscula, símbolo)'
      : 'Password (8+ chars, number, uppercase, symbol)';
  String get make => _es ? 'Marca' : 'Make';
  String get model => _es ? 'Modelo' : 'Model';
  String get year => _es ? 'Año' : 'Year';
  String get color => _es ? 'Color' : 'Color';
  String get licensePlate => _es ? 'Placa' : 'License Plate';

  // ── Driver Login ──────────────────────────────────────────────────────────
  String get driverSignIn =>
      _es ? 'Iniciar sesión como Conductor' : 'Sign in as Driver';
  String get noAccountSignUp =>
      _es ? '¿Sin cuenta? Regístrate' : "Don't have an account? Sign up";
  String get accountBlocked =>
      _es ? 'Tu cuenta ha sido bloqueada' : 'Your account has been blocked';
  String get accountDeactivated => _es
      ? 'Tu cuenta ha sido desactivada'
      : 'Your account has been deactivated';

  // ── Driver Home / Online ──────────────────────────────────────────────────
  String get goOnline => _es ? 'Conectarse' : 'GO ONLINE';
  String get goOffline => _es ? 'Desconectarse' : 'Go Offline';
  String get youreOffline => _es ? 'Estás desconectado' : "You're offline";
  // The offline header alternates smoothly between the two phrasings (user
  // spec 2026-10-14), and the subtitle below states the consequence.
  String get notOnline => _es ? 'No estás en línea' : "You're not online";
  String get offlineNoRideRequests => _es
      ? 'No recibirás ningún pedido de viaje'
      : "You won't receive any ride requests";
  String get goOnlineToEarn =>
      _es ? 'Conéctate para empezar a ganar' : 'Go online to start earning';
  // Hero del sheet offline a medio abrir (user spec 2026-10-16, estilo Dash):
  // headline grande por nivel de demanda + tarjeta con la demanda del sector.
  String get offlineHeroHeadlineHigh =>
      _es ? 'Tu zona está pidiendo drivers' : 'Your area is asking for drivers';
  String get offlineHeroHeadlineMedium =>
      _es ? 'Hay demanda cerca de ti' : "There's demand near you";
  String get offlineHeroHeadlineIdle =>
      _es ? 'Conéctate y comienza a ganar' : 'Go online and start earning';
  String get offlineDemandTitle =>
      _es ? 'Demanda en tu zona' : 'Demand in your area';
  // Sin viajes y Lento conservan calor dorado tenue; el apagado manual es
  // un estado distinto y se muestra en gris.
  String get offlineDemandNoRides => _es ? 'Sin viajes' : 'No rides';
  String get offlineDemandSlow => _es ? 'Lento' : 'Slow';
  String get offlineDemandBusy => _es ? 'Ocupado' : 'Busy';
  String get offlineDemandVeryBusy => _es ? 'Muy ocupado' : 'Very busy';
  String get offlineDemandZoneOff => _es ? 'Zona apagada' : 'Zone off';
  String get offlineDemandYourArea => _es ? 'tu zona' : 'your area';
  String get offlineSchedulesTooltip =>
      _es ? 'Ver viajes agendados' : 'See scheduled rides';
  String get tapGoForTrips => _es
      ? 'Toca IR para encontrar viajes cercanos'
      : 'Tap GO to find trips nearby';
  String get today => _es ? 'Hoy' : 'Today';
  String get weekLabel => _es ? 'Semana' : 'Week';
  String get monthLabel => _es ? 'Mes' : 'Month';
  String get seeMore => _es ? 'Ver más' : 'See more';
  String get tripsLabel => _es ? 'Viajes' : 'Trips';
  String get onlineLabel => _es ? 'En Línea' : 'Online';
  String get recommendedForYou =>
      _es ? 'Recomendado para ti' : 'Recommended for you';
  String get earningsToday => _es ? 'Ganancias de Hoy' : "Today's Earnings";
  String get tripsToday => _es ? 'Viajes Hoy' : 'Trips Today';
  String get hoursOnline => _es ? 'Horas en Línea' : 'Hours Online';
  String get findingTrips => _es ? 'Buscando viajes' : 'Finding trips';
  String get liveActivityOffTitle =>
      _es ? 'Live Activities apagadas' : 'Live Activities are off';
  String get liveActivityOffBody => _es
      ? 'Actívalas en Ajustes para ver las ofertas fuera de la app'
      : 'Turn them on in Settings to see offers outside the app';
  String get youreOnlineStatus => _es ? 'Estás en línea' : "You're online";
  String get safetyHub => _es ? 'Seguridad' : 'Safety';
  String get reservedLabel => _es ? 'Reservas' : 'Reserved';
  String get noScheduledNearby =>
      _es ? 'No hay viajes programados' : 'No scheduled trips';
  String get noScheduledNearbySub => _es
      ? 'Aparecerán aquí cuando alguien reserve un viaje'
      : 'They show up here when someone books and reserves a ride';

  /// Subtitle for the other half of the same card — when there *are* rides.
  /// [noScheduledNearbySub] was shown in both states, so a driver looking at
  /// "3 viajes reservados" was told underneath that they would appear when
  /// someone booked one.
  String get scheduledNearbySub => _es
      ? 'Elige el que te quede de camino'
      : 'Pick the one that fits your route';
  String get scheduledNearbyCount =>
      _es ? 'viajes reservados' : 'rides reserved';
  String get scheduledNearbyCountOne =>
      _es ? 'viaje reservado' : 'ride reserved';
  String get viewAllScheduled => _es ? 'Ver todos' : 'View all';

  /// Shown when the claim is refused because the pickup is in another state.
  /// The backend sends this reason in English; the driver reads it here.
  /// Somebody else claimed it first. Not an error the driver caused, and
  /// not something they can retry — the ride is simply gone.
  // ── How long ago a notification arrived ──
  //
  // Past an hour it reads "1 h 5 min", not "1h". A driver checking why
  // their rating moved wants to line the notice up against a trip they
  // remember, and an hour rounded off cannot be lined up against
  // anything.
  String get agoJustNow => _es ? 'Ahora mismo' : 'Just now';
  String agoMinutes(int m) => _es ? 'Hace $m min' : '$m min ago';
  String agoHours(int h) => _es ? 'Hace $h h' : '$h h ago';
  String agoHoursMinutes(int h, int m) =>
      _es ? 'Hace $h h $m min' : '$h h $m min ago';
  String get agoYesterday => _es ? 'Ayer' : 'Yesterday';
  String agoDays(int d) => _es ? 'Hace $d días' : '$d days ago';
  String agoWeeks(int w) => _es
      ? (w == 1 ? 'Hace una semana' : 'Hace $w semanas')
      : (w == 1 ? 'A week ago' : '$w weeks ago');

  String get scheduledRideTaken => _es
      ? 'Ese viaje programado ya no está disponible — otro conductor lo tomó primero.'
      : 'That scheduled ride is no longer available — another driver took it first.';

  String get scheduledGoOnlineFirst => _es
      ? 'Conéctate para tomar esta reserva: empieza en menos de 45 minutos.'
      : 'Go online to take this reservation — it starts in under 45 minutes.';

  String get scheduledOutOfState => _es
      ? 'Esta reserva es de otro estado. Solo puedes aceptar reservas del estado donde estás activo.'
      : 'This reservation is in another state. You can only take reservations in the state you are active in.';
  String get tripRequest => _es ? 'Solicitud de Viaje' : 'Trip Request';
  String get accept => _es ? 'Aceptar' : 'Accept';

  // ── Password reset, in-app ──
  // `forgotPassword` already exists up in the sign-in block; this reuses it
  // rather than declaring a second one with the same words.
  String get resetPasswordTitle =>
      _es ? 'Cambiar contraseña' : 'Reset password';
  String get resetCodeSent => _es ? 'Revisa tu correo' : 'Check your email';
  String get resetSending => _es ? 'Enviando…' : 'Sending…';
  String resetCodeSentTo(String email) => _es
      ? 'Enviamos un código de verificación a $email. Escríbelo aquí abajo.'
      : 'We sent a verification code to $email. Type it in below.';
  String get resetResend => _es ? 'Enviar otro código' : 'Send another code';
  String resetResendIn(int seconds) => _es
      ? 'Puedes pedir otro en ${seconds}s'
      : 'You can ask for another in ${seconds}s';
  String get resetChooseNew =>
      _es ? 'Elige tu contraseña nueva' : 'Choose your new password';
  String get resetPasswordRules => _es
      ? 'Mínimo 8 caracteres, con una mayúscula, un número y un símbolo.'
      : 'At least 8 characters, with a capital letter, a number and a '
          'symbol.';
  String get newPasswordLabel => _es ? 'Contraseña nueva' : 'New password';
  String get confirmPasswordLabel =>
      _es ? 'Confirmar contraseña' : 'Confirm password';
  String get passwordsDoNotMatch =>
      _es ? 'Las contraseñas no coinciden' : 'The passwords do not match';
  String get passwordChanged =>
      _es ? 'Contraseña actualizada' : 'Password updated';
  String get continueLabel => _es ? 'Continuar' : 'Continue';
  String get decline => _es ? 'Rechazar' : 'Decline';

  // ── Driver Menu / Profile / Settings ──────────────────────────────────────
  String get menu => _es ? 'Menú' : 'Menu';
  String get profile => _es ? 'Perfil' : 'Profile';
  String get tier => _es ? 'Nivel' : 'Tier';
  String get rating => _es ? 'Calificación' : 'Rating';
  String get satisfactionRate =>
      _es ? 'Tasa de Satisfacción' : 'Satisfaction Rate';
  String get acceptanceRate => _es ? 'Tasa de Aceptación' : 'Acceptance Rate';
  String headingTo(String address) =>
      _es ? 'Hacia $address' : 'Heading to $address';
  String get destinationFilterTitle =>
      _es ? '¿Hacia dónde vas?' : 'Where are you heading?';
  String get destinationSearchHint =>
      _es ? 'Buscar destino' : 'Search destination';
  String get destinationResolveFailed => _es
      ? 'No pudimos ubicar esa dirección'
      : "We couldn't locate that address";
  String get destinationSetFailed =>
      _es ? 'No se pudo guardar el destino' : "Couldn't save the destination";
  String get clearDestination => _es ? 'Quitar destino' : 'Clear destination';
  String get offersLifetime =>
      _es ? 'Ofertas (histórico)' : 'Offers (lifetime)';
  String get cancellationRate =>
      _es ? 'Tasa de Cancelación' : 'Cancellation Rate';
  String get onTimeRate => _es ? 'Tasa de Puntualidad' : 'On-Time Rate';
  String get totalTrips => _es ? 'Viajes Totales' : 'Total Trips';
  String get settings => _es ? 'Configuración' : 'Settings';
  String get general => 'General';
  String get manageAccount => _es ? 'Administrar cuenta' : 'Manage account';
  String get nightMode => _es ? 'Modo Nocturno' : 'Night Mode';
  String get accessibility => _es ? 'Accesibilidad' : 'Accessibility';

  // ── Profile Review Gender ─────────────────────────────────────────────────
  String get selectGender => _es ? 'Seleccionar género' : 'Select gender';
  String get men => _es ? 'Hombre' : 'Men';
  String get women => _es ? 'Mujer' : 'Women';
  String get nonbinary => 'Nonbinary';
  String get preferNotToSay => _es ? 'Prefiero no decir' : 'Prefer not to say';

  // ── Help Screen ───────────────────────────────────────────────────────────
  String get helpAndSupport => _es ? 'Ayuda y Soporte' : 'Help & Support';
  String get howCanWeHelp =>
      _es ? '¿Cómo podemos ayudarte hoy?' : 'How can we help you today?';
  String get searchHelpTopics =>
      _es ? 'Buscar temas de ayuda...' : 'Search for help topics...';
  String get contactSupport => _es ? 'Contactar Soporte' : 'Contact Support';
  String get supportConversationDesc => _es
      ? 'Tus mensajes con el equipo de soporte'
      : 'Your messages with the support team';
  String get emailSupport => _es ? 'Correo Electrónico' : 'Email';
  String get callSupport => _es ? 'Llamar' : 'Call';
  String get noResultsFound =>
      _es ? 'No se encontraron resultados' : 'No results found';
  /// Distance under a search result's icon ("2.9 mi"); miles in both.
  String placeDistanceMi(String miles) => '$miles mi';
  String get tryDifferentSearch =>
      _es ? 'Intenta con un término diferente' : 'Try a different search term';
  String get stillNeedHelp =>
      _es ? '¿Aún necesitas ayuda?' : 'Still need help?';
  String get supportAvailable247 => _es
      ? 'Nuestro equipo de soporte está disponible 24/7 para ayudarte.'
      : 'Our support team is available 24/7 to assist you.';
  // 2026-10-29 owner copy: the Help sheet row reads as a support channel,
  // not a generic "live chat".
  String get liveChat =>
      _es ? 'Chat de soporte en vivo' : 'Live chat support';

  // ── Home Screen ───────────────────────────────────────────────────────────
  String get fastRide => _es ? 'Prioritario' : 'Priority';
  String get schedule => _es ? 'Programar' : 'Schedule';
  String get recentActivity => _es ? 'Actividad Reciente' : 'Recent Activity';
  String get noServiceState => _es
      ? 'No hay servicios disponibles en tu estado actualmente.'
      : 'No services available in your state at this time.';
  String get understood => _es ? 'Entendido' : 'OK';
  String get fastRideUnavailable => _es
      ? 'Prioritario solo está disponible cuando hay conductores en línea cerca. Intenta de nuevo en unos minutos.'
      : 'Priority is only available when drivers are online nearby. Please try again in a few minutes.';
  String get fastRideUnavailableTitle =>
      _es ? 'Prioritario No Disponible' : 'Priority Unavailable';
  String get serviceZoneTitle =>
      _es ? 'Zona no disponible' : 'Zone Not Available';
  String get noDriversInState => _es
      ? 'No hay conductores disponibles en este estado'
      : 'No drivers available in this state';
  String get rideLabel => _es ? 'Viajar' : 'Ride';
  String get accountLabel => _es ? 'Cuenta' : 'Account';
  String get verifyIdentityToRide => _es
      ? 'Verifica tu identidad para pedir viajes'
      : 'Verify identity to request rides';
  String get chooseRideType => _es ? 'Elige tipo de viaje' : 'Choose ride type';
  String get airportLabel => _es ? 'Aeropuerto' : 'Airport';
  String get airportSubtitle => _es
      ? 'Reserva un viaje al aeropuerto o desde él'
      : 'Book a ride to or from the airport';
  String get scheduleSubtitle =>
      _es ? 'Programa un viaje para después' : 'Schedule a ride for later';

  // ── Home Screen Additional ─────────────────────────────────────────────────
  String get rideInProgressTitle => _es ? 'Viaje en curso' : 'Ride in progress';
  String get rideInProgressSubtitle => _es
      ? 'Toca para continuar tu viaje actual'
      : 'Tap to resume your current ride';
  String get chooseRide => _es ? 'Elige un viaje' : 'Choose a Ride';
  String get pickYourOption => _es ? 'Elige tu opción' : 'Pick your option';
  String get homeLabel => _es ? 'Casa' : 'Home';
  String get workLabel => _es ? 'Trabajo' : 'Work';
  String get addLabel => _es ? 'Agregar' : 'Add';
  String get place1Label => _es ? 'Lugar 1' : 'Place 1';
  String get place2Label => _es ? 'Lugar 2' : 'Place 2';
  String get promoTripsLabel => _es ? 'viajes' : 'rides';
  String get editAddressLabel => _es ? 'Editar Dirección' : 'Edit Address';
  String get requestRideLabel => _es ? 'Solicitar Viaje' : 'Request a Ride';
  String get promoOff => _es ? '10% desc' : '10% off';
  String get promoTrips => _es ? 'viajes' : 'rides';
  String get whereTo => _es ? '¿A dónde?' : 'Where to?';

  // ── Ride Request ──────────────────────────────────────────────────────────
  String get comfortableSedan => _es ? 'Sedán cómodo' : 'Comfortable sedan';
  String get pleaseSelectDateTime => _es
      ? 'Por favor selecciona fecha y hora para tu viaje programado'
      : 'Please select a date and time for your scheduled ride';
  String get cannotSchedulePast => _es
      ? 'No se puede programar un viaje en el pasado. Selecciona una fecha y hora futuras.'
      : 'Cannot schedule a ride in the past. Please select a future date and time.';
  String get schedule30MinAdvance => _es
      ? 'Los viajes programados deben ser con al menos 30 minutos de anticipación'
      : 'Scheduled rides must be at least 30 minutes in advance';
  String get scheduleMax30Days => _es
      ? 'No se pueden programar viajes con más de 30 días de anticipación'
      : 'Cannot schedule rides more than 30 days in advance';

  // ── Login Verify ──────────────────────────────────────────────────────────
  String get connectionError => _es
      ? 'Error de conexión — ¿está el servidor activo?'
      : 'Connection error — is the server running?';
  String get verifyAndSignIn =>
      _es ? 'Verificar e Iniciar Sesión' : 'Verify & Sign In';
  String enterCodeSentTo(String contact) => _es
      ? 'Introduce el código enviado a $contact.'
      : 'Enter the code sent to $contact.';
  // Freeway exit chip word (2026-09-30): "Salida 155" / "Exit 155".
  String get navExitNumber => _es ? 'Salida' : 'Exit';
  // 12 h shift cap (2026-09-27): app timer + server-side push share it.
  String get shiftEnded12h => _es
      ? 'Estuviste en línea 12 horas — tu turno se cerró.'
      : 'You were online for 12 hours — your shift ended.';
  // 12h cap → 6h rest (2026-10-27 owner spec): after the cap the GO button
  // shows a rest countdown, then "ya puedes conectarte" before GO ONLINE.
  String get restTitle => _es ? 'Descanso' : 'Rest';
  String get restReady => _es ? 'Ya puedes conectarte' : 'You can go online';
  String restRemainingLabel(String time) =>
      _es ? 'Descanso restante: $time' : 'Rest remaining: $time';
  // Registration date-of-birth gate (2026-09-27): riders 18+, drivers 25+.
  String dobMinAge(int age) => _es
      ? 'Debes tener al menos $age años.'
      : 'You must be at least $age years old.';

  // ── Ride Options ──────────────────────────────────────────────────────────
  String get confirmRide => _es ? 'Confirmar Viaje' : 'Confirm Ride';
  String confirmRideWithDetails(String name, String price) =>
      _es ? 'Confirmar $name · $price' : 'Confirm $name · $price';

  // ── Rider Tracking ────────────────────────────────────────────────────────
  String get friendlyDriver => _es ? 'Conductor amigable' : 'Friendly driver';
  String get cleanCar => _es ? 'Auto limpio' : 'Clean car';
  String get goodDriving => _es ? 'Buen manejo' : 'Good driving';
  String get aboveAndBeyond => _es ? 'Se esforzó más' : 'Above and beyond';
  String get greatMusic => _es ? 'Buena música' : 'Great music';
  String get goodConversation =>
      _es ? 'Buena conversación' : 'Good conversation';
  String get minLabel => _es ? 'Min' : 'Min';
  String get yourDriverArrived =>
      _es ? 'Tu conductor ha llegado' : 'Your driver has arrived';
  String get yourDriverArrivedExcl =>
      _es ? '¡Tu conductor ha llegado!' : 'Your driver has arrived!';
  String driverWaitingAt(String firstName, String color, String model) => _es
      ? '$firstName te espera en el punto de recogida en un $color $model.'
      : '$firstName is waiting at the pickup spot in a $color $model.';
  String get onTripToDestination =>
      _es ? 'En viaje al destino' : 'On trip to destination';
  String get driverEnRoute =>
      _es ? 'Tu conductor está en camino' : 'Your driver is on the way';
  String get driverEnRouteHeader =>
      _es ? 'Conductor en camino' : 'Driver on the way';
  String get typeAMessage =>
      _es ? 'Escribe un mensaje...' : 'Type a message...';
  String get onTheWayToDestination =>
      _es ? 'En camino a tu destino' : 'On the way to your destination';
  String get driverIsWaitingForYou =>
      _es ? '¡El conductor te está esperando!' : 'Driver is waiting for you!';
  String get driverHasArrived =>
      _es ? 'Tu conductor ha llegado' : 'Your driver has arrived';
  String get onWayToDestination =>
      _es ? 'En camino a tu destino' : 'On the way to your destination';
  String get arrivingAtDestination =>
      _es ? 'Llegando a tu destino' : 'Arriving at your destination';
  String get driverOnTheWayCard =>
      _es ? 'Tu conductor ya va en camino' : 'Your driver is on the way';
  String driverArrivesInEstimate(int minutes) => _es
      ? 'Tu conductor llega en un estimado de $minutes min'
      : 'Your driver arrives in about $minutes min';
  String get driverAlmostHereCard =>
      _es ? 'Tu conductor está casi aquí' : 'Your driver is almost here';
  String get driverArrivingCard =>
      _es ? 'El driver está por llegar' : 'Your driver is almost here';
  String get driverAtPickupSpot => _es
      ? 'Tu conductor está en el punto de recogida 📍'
      : 'Your driver is at the pickup spot 📍';
  String get driverWaitingAtPickup =>
      _es ? '¡El conductor te está esperando!' : 'Driver is waiting for you!';
  String get driverWaitingForYou =>
      _es ? 'Tu conductor te está esperando' : 'Your driver is waiting for you';
  String get onWayToDestinationCard =>
      _es ? 'En camino a tu destino' : 'On the way to your destination';
  String get arrivingAtDestinationCard =>
      _es ? 'Llegando a tu destino' : 'Arriving at your destination';
  String get waitingForDriver =>
      _es ? 'Buscando conductor...' : 'Looking for a driver...';
  String get waitingForDriverCard =>
      _es ? 'Esperando conductor...' : 'Waiting for driver...';
  String get youHaveArrived => _es ? '¡Has llegado!' : 'You have arrived!';
  String get whatWentWell => _es ? '¿Qué salió bien?' : 'What went well?';
  String get showMore => _es ? 'Mostrar más' : 'Show more';
  String get showLess => _es ? 'Mostrar menos' : 'Show less';
  String get pickupLocation => _es ? 'Lugar de recogida' : 'Pickup location';
  String get destinationLabel => _es ? 'Destino' : 'Destination';
  String get driverArriveInstruction => _es
      ? 'El conductor llegará al mismo lado de la calle que tu punto de recogida'
      : 'Driver will arrive on the same side of the street as your pickup spot';
  String get topRatedDriver =>
      _es ? 'Conductor mejor valorado' : 'Top-rated driver';
  String get leaveAnonymousFeedback =>
      _es ? 'Dejar comentario anónimo' : 'Leave anonymous feedback';
  String get favoriteThisDriver =>
      _es ? 'Agregar conductor como favorito' : 'Favorite this driver';
  String get favoriteDriverNote => _es
      ? 'Priorizaremos a tus conductores favoritos para viajes programados'
      : "We'll prioritize your favorite drivers for scheduled rides";
  String get meetDriverAtPickup => _es
      ? 'Encuéntrate con el conductor en el punto de recogida en'
      : 'Meet driver at pickup spot on';
  String get callingYouBack => _es
      ? 'Te estamos llamando para conectarte…'
      : "We're calling you to connect you…";
  String get callUnavailable => _es
      ? 'No se pudo iniciar la llamada — inténtalo de nuevo'
      : 'Could not place the call — please try again';
  String get enterCustomAmount =>
      _es ? 'Ingresar monto personalizado' : 'Enter custom amount';
  String get cancelCustomTip =>
      _es ? 'Cancelar propina personalizada' : 'Cancel custom tip';
  String messageDriver(String name) =>
      _es ? 'Mensaje para $name' : 'Message $name';
  String tipFor(String name) =>
      _es ? 'Tu propina para $name' : 'Your tip for $name';

  // ── Pickup Dropoff Search ──────────────────────────────────────────────────
  String get currentLocationDefault =>
      _es ? 'Ubicación actual' : 'Current location';
  String get chooseOnMap => _es ? 'Elegir en mapa' : 'Choose on map';
  String get setHomeAddress =>
      _es ? 'Establecer dirección de casa' : 'Set home address';
  String get setWorkAddress =>
      _es ? 'Establecer dirección de trabajo' : 'Set work address';
  String get pickLocationOnMap =>
      _es ? 'Elige ubicación en el mapa' : 'Pick location on map';
  String get setAddressFor =>
      _es ? 'Establecer dirección para' : 'Set address for';
  String searchAddressFor(String place) =>
      _es ? 'Buscar dirección para $place' : 'Search address for $place';
  String get typeToSearchAddress =>
      _es ? 'Escribe para buscar dirección' : 'Type to search address';
  // 2026-10-29 owner copy for every rider cancel dialog.
  String get cancelTripConfirm => _es
      ? '¿Estás seguro que quieres cancelar el viaje?'
      : 'Are you sure you want to cancel the trip?';
  String get cancelFeeWarning => _es
      ? 'Se te puede cobrar una tarifa de cancelación.'
      : 'You may be charged a cancellation fee.';
  String get yesCancelTrip => _es ? 'Sí, cancelar viaje' : 'Yes, cancel trip';
  String get noContinueTrip => _es ? 'No, continuar' : 'No, continue';
  /// Body of the post-assignment cancel dialog. The free window and the fee
  /// are parameters so the copy can never drift from what the backend
  /// charges (trips.py: `minutes_elapsed > 2` → 5.00).
  String cancelAfterAssignBody({required int freeMinutes, required String fee}) => _es
      ? 'Tu conductor ya va en camino. Puedes cancelar al instante: es gratis dentro de los primeros $freeMinutes minutos después de la asignación del conductor; después aplica una tarifa de cancelación de \$$fee.'
      : 'Your driver is already on the way. You can cancel instantly: it is free within the first $freeMinutes minutes after driver assignment; after that, a \$$fee cancellation fee applies.';
  /// Thin inline refresh hint (support chat): the screen paints from cache
  /// first and this is all the user sees of the network.
  String get syncingLabel => _es ? 'actualizando…' : 'updating…';
  String get sendCancellationRequest =>
      _es ? 'Cancelar viaje ahora' : 'Cancel trip now';
  String get cancelRequestSentToSupport =>
      _es ? 'Viaje cancelado.' : 'Trip cancelled.';
  // ── Chat ──────────────────────────────────────────────────────────────────
  String get connectionIssueRetrying => _es
      ? 'Problema de conexión - reintentando...'
      : 'Connection issue - retrying...';
  String get retryLabel => _es ? 'Reintentar' : 'Retry';

  // ── Trip Receipt ──────────────────────────────────────────────────────────
  String get couldNotSendReceipt => _es
      ? 'No se pudo enviar el recibo. Intenta más tarde.'
      : 'Could not send receipt. Try again later.';
  String get distance => _es ? 'Distancia' : 'Distance';
  String get duration => _es ? 'Duración' : 'Duration';
  String get completed => _es ? 'Completado' : 'Completed';

  // ── Ride Rating ────────────────────────────────────────────────────────────
  String get submitRating => _es ? 'Enviar Calificación' : 'Submit Rating';
  String submitWithTip(String amount) =>
      _es ? 'Enviar · propina \$$amount' : 'Submit · \$$amount tip';
  String get ratingPoor => _es ? 'Malo' : 'Poor';
  String get ratingBelowAverage =>
      _es ? 'Por Debajo del Promedio' : 'Below Average';
  String get ratingAverage => _es ? 'Regular' : 'Average';
  String get ratingGreat => _es ? 'Genial' : 'Great';
  String get ratingExcellent => _es ? '¡Excelente!' : 'Excellent!';

  // ── Driver Menu ────────────────────────────────────────────────────────────
  String get menuTitle => _es ? 'Menú' : 'Menu';
  String get opportunities => _es ? 'Oportunidades' : 'Opportunities';
  String get findMoreEarnings =>
      _es ? 'Encuentra más ganancias' : 'Find more earnings';
  String get cruiseLevelLabel => _es ? 'Nivel Cruise' : 'Cruise Level';
  String get workHub => _es ? 'Centro de Trabajo' : 'Work Hub';
  String get deliveryAndServices =>
      _es ? 'Entrega y servicios' : 'Delivery & services';
  String get referFriends => _es ? 'Referir Amigos' : 'Refer Friends';
  String get earnBonuses => _es ? 'Gana bonificaciones' : 'Earn bonuses';
  String get scheduledTripsMenu =>
      _es ? 'Viajes Programados' : 'Scheduled Rides';
  String get upcomingRides =>
      _es ? 'Viajes asignados próximos' : 'Upcoming assigned rides';
  String get vehiclesLabel => _es ? 'Vehículos' : 'Vehicles';
  String get yourCarDetails => _es ? 'Detalles de tu auto' : 'Your car details';
  String get documentsLabel => _es ? 'Documentos' : 'Documents';
  String get licenseAndInsurance =>
      _es ? 'Licencia y seguro' : 'License & insurance';
  String get insuranceLabel => _es ? 'Seguro' : 'Insurance';
  String get coverageInfo => _es ? 'Información de cobertura' : 'Coverage info';
  String get taxInfo => _es ? 'Info de Impuestos' : 'Tax Info';
  String get taxDocsAndForms =>
      _es ? 'Documentos e impuestos' : 'Tax documents & forms';
  String get payoutMethodsLabel => _es ? 'Métodos de pago' : 'Payout methods';
  String get bankAndPaymentSetup =>
      _es ? 'Configuración bancaria' : 'Bank & payment setup';
  String get plusCard => _es ? 'Tarjeta Plus' : 'Plus Card';
  String get cruiseDebitCard =>
      _es ? 'Tarjeta de débito Cruise' : 'Cruise debit card';
  String get learningCenter =>
      _es ? 'Centro de Aprendizaje' : 'Learning Center';
  String get tipsAndGuides => _es ? 'Consejos y guías' : 'Tips & guides';
  String get bugReporter => _es ? 'Reportar Error' : 'Bug Reporter';
  String get reportIssues => _es ? 'Reportar problemas' : 'Report issues';
  String get signOut => _es ? 'Cerrar sesión' : 'Sign out';
  String get logOutAccount =>
      _es ? 'Cerrar sesión de tu cuenta' : 'Log out of your account';
  String get moreWaysToEarn =>
      _es ? 'Más formas de ganar' : 'More ways to earn';
  String get manageSectionLabel => _es ? 'Administrar' : 'Manage';
  String get moneySectionLabel => _es ? 'Dinero' : 'Money';
  String get resourcesSectionLabel => _es ? 'Recursos' : 'Resources';
  String get helpLabel => _es ? 'Ayuda' : 'Help';
  String get safetyLabel => _es ? 'Seguridad' : 'Safety';
  String get aboutLabel => _es ? 'Acerca de' : 'About';

  // ── Driver Settings ────────────────────────────────────────────────────────
  String get settingsTitle => _es ? 'Configuración' : 'Settings';
  String get editAccountDetails =>
      _es ? 'Editar detalles de tu cuenta' : 'Edit your account details';
  String get dataPrivacySettings =>
      _es ? 'Configuración de privacidad' : 'Data & privacy settings';
  String get editAddress => _es ? 'Editar Dirección' : 'Edit Address';
  String get homeWorkAddresses =>
      _es ? 'Direcciones de casa y trabajo' : 'Home & work addresses';
  String get generalLabel => _es ? 'General' : 'General';
  String get accessibilityLabel => _es ? 'Accesibilidad' : 'Accessibility';
  String get accessibilityFeatures =>
      _es ? 'Funciones de accesibilidad' : 'Accessibility features';

  // Accessibility screen strings
  String get textSize => _es ? 'Tamaño del texto' : 'Text Size';
  String get textSizePreview =>
      _es ? 'Vista previa del texto' : 'Text size preview';
  String get highContrast => _es ? 'Alto contraste' : 'High Contrast';
  String get highContrastDesc =>
      _es ? 'Aumentar contraste de colores' : 'Increase color contrast';
  String get reduceMotion => _es ? 'Reducir movimiento' : 'Reduce Motion';
  String get reduceMotionDesc =>
      _es ? 'Minimizar animaciones' : 'Minimize animations';
  String get screenReaderHints =>
      _es ? 'Pistas para lector de pantalla' : 'Screen Reader Hints';
  String get screenReaderHintsDesc => _es
      ? 'Descripciones adicionales para accesibilidad'
      : 'Extra descriptions for accessibility';
  String get colorBlindMode => _es ? 'Modo daltónico' : 'Color Blind Mode';
  String get colorBlindNone => _es ? 'Ninguno' : 'None';
  String get colorBlindProtanopia =>
      _es ? 'Protanopia (rojo-verde)' : 'Protanopia (red-green)';
  String get colorBlindDeuteranopia =>
      _es ? 'Deuteranopia (verde-rojo)' : 'Deuteranopia (green-red)';
  String get colorBlindTritanopia =>
      _es ? 'Tritanopia (azul-amarillo)' : 'Tritanopia (blue-yellow)';
  String get hapticFeedback => _es ? 'Vibración háptica' : 'Haptic Feedback';
  String get hapticFeedbackDesc =>
      _es ? 'Vibraciones para acciones' : 'Vibrations for actions';

  String get appAppearance => _es ? 'Apariencia de la app' : 'App appearance';
  String get siriShortcuts =>
      _es ? 'Accesos directos de Siri' : 'Siri Shortcuts';
  String get voiceCommands => _es ? 'Comandos de voz' : 'Voice commands';
  String get communicationLabel => _es ? 'Comunicación' : 'Communication';
  String get messagePreferences =>
      _es ? 'Preferencias de mensajes' : 'Message preferences';
  String get navigationLabel => _es ? 'Navegación' : 'Navigation';
  String get mapsRoutingPrefs =>
      _es ? 'Preferencias de mapas y rutas' : 'Maps & routing preferences';
  String get soundsAndVoice => _es ? 'Sonidos y Voz' : 'Sounds & Voice';
  String get audioVoiceSettings =>
      _es ? 'Configuración de audio y voz' : 'Audio & voice settings';

  // ── Driver Earnings ────────────────────────────────────────────────────────
  String get earningsTitle => _es ? 'Ganancias' : 'Earnings';
  String get cashOut => _es ? 'Retirar' : 'Cash Out';
  String get thisWeek => _es ? 'Esta Semana' : 'This Week';
  String get thisMonth => _es ? 'Este Mes' : 'This Month';

  // ── Cruise Level, rebuilt layout ──
  String get cruiseAverageRating =>
      _es ? 'Calificación media' : 'Average rating';
  String get cruisePerformanceMetrics => _es ? 'RENDIMIENTO' : 'PERFORMANCE';
  String cruiseYourRewards(String tier) =>
      _es ? 'Tus recompensas $tier' : 'Your $tier rewards';
  String get cruiseEarnMore => _es ? 'Gana más' : 'Get more earnings';
  String get cruiseKeepDriving => _es
      ? 'Sigue conduciendo para desbloquearlo'
      : 'Keep driving to unlock it';
  String cruiseUnlock(String tier) =>
      _es ? 'Desbloquear $tier' : 'Unlock $tier';
  String cruiseFocusOn(int remaining, int total) => _es
      ? 'Te faltan $remaining de $total requisitos'
      : 'Focus on $remaining of $total requirements';
  String get cruiseAllRequirementsMet =>
      _es ? 'Cumples todos los requisitos' : 'You meet every requirement';
  String cruiseGoal(String goal) => _es ? 'Meta: $goal' : 'Goal: $goal';
  String get cruiseGoalMet => _es ? 'Cumplido' : 'Met';
  String get cruiseFocusArea => _es ? 'A mejorar' : 'Focus area';
  String get cruiseAllTime => _es ? 'Desde que empezaste' : 'Since you started';

  // ── How Cruise Level works ──
  // Every claim below is checked against cruise_level_agent.compute_tier(),
  // which reads completed trips and the average rating and nothing else.
  String get cruiseLearnMore => _es ? 'Saber más' : 'Learn more';
  String get cruiseHowItWorks =>
      _es ? 'Cómo funciona Cruise Level' : 'How Cruise Level Works';
  String get cruiseWhatIsRequired => _es
      ? '¿Qué se necesita para cada nivel?'
      : "What's required for each level?";
  String get cruiseCriteriaIntro => _es
      ? 'Tu nivel depende de dos cosas: cuántos viajes has completado y tu '
          'calificación media. Necesitas cumplir las dos para llegar a un '
          'nivel.'
      : 'Your level comes down to two things: how many trips you have '
          'completed and your average rating. You need to meet both to reach '
          'a level.';
  String get cruiseLevelColumn => _es ? 'NIVEL' : 'LEVEL';
  String get cruiseYouColumn => _es ? 'Tú' : 'You';
  // Short enough to fit their columns at 11.5px — the full names ellipsize.
  String get cruiseTripsColumn => _es ? 'VIAJES' : 'TRIPS';
  String get cruiseRatingColumn => _es ? 'CALIF.' : 'RATING';
  String get cruiseStartHere => _es ? 'Inicio' : 'Start';
  String get cruiseHowYouMoveUp => _es ? 'Cómo subes' : 'How you move up';
  String get cruiseHowYouMoveUpBody => _es
      ? 'Los viajes se acumulan desde tu primer día y no se reinician a fin '
          'de mes. Revisamos tu nivel cada vez que terminas un viaje y cada '
          'vez que un pasajero te califica, así que subes en cuanto cumples '
          'los dos requisitos: no hay que esperar a nada.'
      : 'Trips add up from your first day and do not reset at the end of the '
          'month. We check your level every time you finish a trip and every '
          'time a rider rates you, so you move up as soon as you meet both '
          'requirements — there is nothing to wait for.';
  String get cruiseAboutTheRates =>
      _es ? 'Sobre las tasas de rendimiento' : 'About the performance rates';
  String get cruiseAboutTheRatesBody => _es
      ? 'Tu tasa de aceptación, cancelación, satisfacción y puntualidad son '
          'informativas: te muestran cómo vas, pero no cuentan para tu nivel '
          'ni para tu calificación. Lo único que decide tu nivel son los '
          'viajes completados y las estrellas que te dejan los pasajeros.'
      : 'Your acceptance, cancellation, satisfaction and on-time rates are '
          'there for information: they show you how you are doing, but they '
          'count toward neither your level nor your rating. The only things '
          'that decide your level are completed trips and the stars riders '
          'leave you.';

  String get cruiseKeepingYourLevel =>
      _es ? 'Cómo conservas tu nivel' : 'Keeping your level';
  String get cruiseKeepingYourLevelBody => _es
      ? 'Los viajes completados nunca bajan, pero tu calificación sí puede '
          'bajar. Si cae por debajo del mínimo de tu nivel, bajas un nivel y '
          'te avisamos. Vuelves a subir en cuanto tu calificación se '
          'recupera.'
      : 'Completed trips never go down, but your rating can. If it falls '
          'below your level\'s minimum you drop a level, and we let you know. '
          'You go back up as soon as your rating recovers.';

  // ── Payout methods, rebuilt layout ──
  String get payoutYourMethods =>
      _es ? 'Tus métodos de cobro' : 'Your payout methods';
  // Monday, because that is when the scheduler actually fires — see
  // _PAYOUT_WEEKDAY = 0 in backend/main.py. This line has said Tuesday and
  // Wednesday at different times; neither was ever the run day.
  String get payoutMethodsIntro => _es
      ? 'Tus ganancias se depositan cada lunes, salvo que pidas retirarlas '
          'antes a tu tarjeta de débito.'
      : 'Your earnings are deposited every Monday, unless you ask to cash '
          'out sooner to your debit card.';
  String get payoutExpressPay => _es ? 'Retiro exprés' : 'Express Pay';
  String get payoutWeekly => _es ? 'Pago semanal' : 'Weekly payouts';
  String get payoutOnRequest => _es ? 'A petición' : 'On request';
  String get payoutActive => _es ? 'Activo' : 'Active';
  String get payoutSetUp => _es ? 'Configurar' : 'Set up';
  String get payoutExpressPayDesc => _es
      ? 'Cobra cuando quieras, con una comisión'
      : 'Cash out whenever you like, for a fee';
  String get payoutWeeklyDesc =>
      _es ? 'Cada lunes, sin comisión' : 'Every Monday, no fee';
  String payoutEndingIn(String last4) =>
      _es ? 'Terminada en •$last4' : 'Ending in •$last4';

  String get payoutUpdateCard =>
      _es ? 'Actualizar tarjeta' : 'Update debit card';
  // "Retiro instantáneo" / "Instant cashout", matching the card that opens
  // this sheet. It said "Retiro exprés" / "Express Pay", a product name
  // nothing else in the app shows any more.
  String get payoutUpdateCardDesc => _es
      ? 'Con el Retiro instantáneo puedes cobrar tus ganancias cuando '
          'quieras, con una pequeña comisión cada vez.'
      : 'With Instant cashout you can cash out your earnings whenever you '
          'want, for a small fee each time.';
  String get payoutKeepSecure =>
      _es ? 'Protege tus ganancias' : 'Keep your earnings secure';
  String get payoutKeepSecureCard => _es
      ? 'Nunca pongas la tarjeta de otra persona para tus ganancias. '
          'Cruise jamás te pedirá que añadas una tarjeta concreta.'
      : "Never enter someone else's card for your earnings. Cruise will "
          'never ask you to add a specific card.';
  // ── Payout methods, card layout ──
  //
  // One card per way of getting paid, each answering the same three
  // questions in the same order: what it costs, when it lands, and where.
  String get payoutAvailableSection => _es ? 'Disponibles' : 'Available';
  String get payoutFeeFree => _es ? 'Sin comisión' : 'Free';
  String payoutFeePercent(String rate, String min) =>
      _es ? '$rate de comisión (mín. $min)' : '$rate fee (min $min)';
  String get payoutWhenWeekly => _es
      ? 'Cada lunes · llega en 1–2 días hábiles'
      : 'Every Monday · arrives in 1–2 business days';
  String get payoutWhenInstant => _es
      ? 'Cuando quieras · llega en minutos'
      : 'Whenever you want · arrives in minutes';
  String get payoutNoBankLinked =>
      _es ? 'Sin cuenta vinculada' : 'No account linked';
  String get payoutNoCardLinked =>
      _es ? 'Sin tarjeta vinculada' : 'No card linked';
  String get payoutAddBank =>
      _es ? 'Agregar cuenta bancaria' : 'Add a bank account';
  String get payoutAddCard =>
      _es ? 'Agregar tarjeta de débito' : 'Add a debit card';
  String get payoutChangeBank => _es ? 'Cambiar cuenta' : 'Change account';
  String get payoutChangeCard => _es ? 'Cambiar tarjeta' : 'Change card';
  String payoutInstantMinimum(String amount) =>
      _es ? 'Mínimo $amount por retiro' : 'Minimum $amount per cashout';
  String get payoutHelpTitle => _es ? '¿Cómo te pagamos?' : 'How you get paid';
  String get payoutHelpWeekly => _es
      ? 'Cada lunes enviamos tus ganancias a tu cuenta bancaria, sin '
          'comisión. Suelen llegar en uno o dos días hábiles.'
      : 'Every Monday we send your earnings to your bank account, with no '
          'fee. They usually arrive within one or two business days.';
  // ── Cash out screen ──
  //
  // One page, one action. The balance, the day it empties on its own, and
  // the button that empties it sooner.
  String get cashoutAvailableBalance =>
      _es ? 'Saldo disponible' : 'Available balance';
  String cashoutAutoTransferOn(String date) => _es
      ? 'La transferencia semanal se hará el $date'
      : 'Weekly auto-transfer will initiate on $date';
  String get cashoutInstantButton =>
      _es ? 'Retiro instantáneo' : 'Instant Cash out';
  String cashoutFeeLine(String fee, String net) =>
      _es ? 'Comisión $fee · recibes $net' : 'Fee $fee · you receive $net';
  String get cashoutProcessing =>
      _es ? 'Procesando tu retiro…' : 'Processing your cash out…';
  String get cashoutProcessingHint => _es
      ? 'No cierres la app. Esto toma unos segundos.'
      : 'Keep the app open. This takes a few seconds.';
  String cashoutBelowMinimum(String amount) => _es
      ? 'Necesitas al menos $amount para retirar'
      : 'You need at least $amount to cash out';
  String get cashoutNeedCard => _es
      ? 'Agrega una tarjeta de débito para retirar al instante'
      : 'Add a debit card to cash out instantly';
  String get cashoutAddCardAction => _es ? 'Agregar tarjeta' : 'Add a card';
  // Seven days is Stripe's verification window on a newly attached card,
  // not a waiting period we invented — say so, or it reads as us holding
  // the driver's money back.
  String cashoutCardVerifying(int days) => _es
      ? days == 1
          ? 'Tu tarjeta está en verificación. Podrás retirar mañana.'
          : 'Tu tarjeta está en verificación. Podrás retirar en $days días.'
      : days == 1
          ? 'Your card is being verified. You can cash out tomorrow.'
          : 'Your card is being verified. You can cash out in $days days.';
  String get cashoutComingSoon => _es
      ? 'El retiro instantáneo estará disponible muy pronto'
      : 'Instant Cash out is coming soon';
  String get cashoutUnavailable => _es
      ? 'El retiro instantáneo no está disponible ahora mismo'
      : 'Instant Cash out is not available right now';
  String get cashoutNothingToWithdraw =>
      _es ? 'No tienes saldo para retirar' : 'You have nothing to cash out';
  String get cashoutFailed => _es
      ? 'No pudimos completar el retiro. Intenta de nuevo o escribe a soporte.'
      : 'We could not complete the cash out. Try again or contact support.';
  String get cashoutInsufficient =>
      _es ? 'Saldo insuficiente.' : 'Insufficient balance.';
  String get cashoutNoStripeAccount => _es
      ? 'Todavía no puedes cobrar: termina de configurar tus pagos en '
          'Métodos de pago.'
      : 'You cannot be paid yet — finish setting up your payouts in Payout '
          'methods.';
  // Stripe said no before any money moved. Saying so is the whole point:
  // the balance on screen did not change and the driver should not spend
  // the next minute wondering whether it did.
  String get cashoutNotStarted => _es
      ? 'No pudimos iniciar el retiro. Tu saldo está intacto, inténtalo de '
          'nuevo.'
      : 'We could not start the cash out. Your balance is untouched — please '
          'try again.';
  // The request timed out. It may well have gone through, and telling them
  // it failed would be a guess — one they can check for themselves.
  String get cashoutUncertain => _es
      ? 'Tardó más de lo normal. Puede que sí haya salido: revisa el '
          'historial en un minuto antes de intentar otra vez.'
      : 'That took longer than usual. It may still have gone through — check '
          'your payout history in a minute before trying again.';
  // The instant leg failed but the money already left the platform, so it
  // lands on the normal weekly schedule instead. Not an error — a slower
  // arrival, and the driver has to be told which one happened.
  String get cashoutQueuedInstead => _es
      ? 'Tu retiro se envió, pero no pudo salir al instante. Llegará a tu '
          'cuenta en 1–2 días hábiles.'
      : 'Your cash out was sent, but it could not go out instantly. It will '
          'reach your account in 1–2 business days.';

  // ── Cash out history ──
  //
  // Two groups, split by whether the money has landed. Every row names
  // which of the two ways it moved, because an instant cashout the driver
  // asked for and the Monday transfer that happens on its own otherwise
  // look identical: a date and an amount.
  String get cashoutInitiatedBy =>
      _es ? 'Iniciado por Cruise' : 'Initiated by Cruise';
  String get cashoutInitiatedNote => _es
      ? 'Tu pago se depositará en tu cuenta en 2–3 días hábiles.'
      : 'Your payment will deposit to your bank in 2–3 business days.';
  // "Enviado", not "Depositado en el banco".
  //
  // A row reaches this section the moment Stripe accepts the transfer, which
  // for the Monday run is about two business days before the money is in
  // anyone's bank. Calling that "deposited" sends drivers to check an
  // account that has nothing in it yet. The note below carries the two real
  // arrival times, because they differ by method and a section heading
  // cannot say both.
  String get cashoutDeposited => _es ? 'Enviado' : 'Sent';
  String get cashoutDepositedNote => _es
      ? 'Los depósitos semanales tardan 2–3 días hábiles en llegar a tu '
          'banco. Los retiros instantáneos llegan a tu tarjeta en minutos.'
      : 'Weekly deposits take 2–3 business days to reach your bank. Instant '
          'cashouts reach your card in minutes.';
  String get cashoutRowInstant =>
      _es ? 'Retiro instantáneo' : 'Instant cashout';
  String get cashoutRowWeekly => _es ? 'Depósito semanal' : 'Weekly deposit';
  String get cashoutHistoryEmpty => _es
      ? 'Todavía no has recibido ningún pago.'
      : 'You have not been paid yet.';
  String get cashoutHistoryUnavailable => _es
      ? 'No pudimos cargar tu historial de pagos.'
      : 'We could not load your payout history.';
  String get cashoutDetailTitle => _es ? 'Detalle del pago' : 'Payment detail';
  String get cashoutDetailGross => _es ? 'Monto' : 'Amount';
  String get cashoutDetailFee => _es ? 'Comisión' : 'Fee';
  String get cashoutDetailNet => _es ? 'Recibiste' : 'You received';
  String get cashoutDetailMethod => _es ? 'Método' : 'Method';
  String get cashoutDetailStatus => _es ? 'Estado' : 'Status';
  String get cashoutDetailDate => _es ? 'Fecha' : 'Date';
  // "Enviado", for the same reason the section is: Stripe accepting the
  // transfer is not the money being in a bank account.
  String get cashoutStatusCompleted => _es ? 'Enviado' : 'Sent';
  String get cashoutStatusProcessing => _es ? 'En camino' : 'On its way';

  String get payoutHelpInstant => _es
      ? 'Si no quieres esperar al lunes, retira cuando quieras a tu tarjeta '
          'de débito. La comisión es de 1.5% (mínimo \$0.50) y el retiro '
          'mínimo es de \$50.'
      : 'If you would rather not wait for Monday, cash out to your debit '
          'card whenever you want. The fee is 1.5% (minimum \$0.50) and the '
          'smallest cashout is \$50.';

  // ── Earnings screen, rebuilt layout ──
  String get earningsPeriodDay => _es ? 'Hoy' : 'Today';
  String get earningsPeriodWeek => _es ? 'Semana' : 'Week';
  String get earningsPeriodMonth => _es ? 'Mes' : 'Month';
  String get earningsPeriodYear => _es ? 'Año' : 'Year';
  String get earningsNoneYet =>
      _es ? 'Aún no hay ganancias' : 'No earnings yet';
  String get earningsYourStats => _es ? 'Tus estadísticas' : 'Your stats';
  String get earningsActions => _es ? 'Acciones' : 'Actions';
  String get earningsStatsCard => _es ? 'Ganancias' : 'Earnings';
  String get earningsPerOnlineHour =>
      _es ? 'por hora en línea' : 'per online hour';
  String get earningsExcludingTips => _es ? 'sin propinas' : 'excluding tips';
  String get earningsDrivingCard => _es ? 'Conducción' : 'Driving';
  String get earningsRidesCompleted =>
      _es ? 'Viajes completados' : 'Rides completed';
  String get earningsRidesRejected =>
      _es ? 'Viajes rechazados' : 'Rides rejected';
  String get earningsTipsCard => _es ? 'Propinas' : 'Tips';
  String earningsFromTrips(int n) => _es ? 'de $n viajes' : 'from $n trips';
  String get earningsHideMine =>
      _es ? 'Ocultar mis ganancias' : 'Hide my earnings';
  String get earningsHideMineDesc => _es
      ? 'Tapa el importe del mapa; deja solo el \$'
      : 'Covers the amount on the map, leaving just the \$';
  String get earningsPayoutHistory =>
      _es ? 'Historial de pagos' : 'Payout history';
  String get earningsPayoutMethods =>
      _es ? 'Métodos de cobro' : 'Payout methods';
  String get earningsPayoutMethodsDesc =>
      _es ? 'Dónde recibes tu dinero' : 'Where your money arrives';
  String get earningsAvailable => _es ? 'disponible' : 'available';

  /// Hours and minutes, never a decimal — "5.5h" is not a time.
  String earningsOnlineTime(int hours, int minutes) {
    if (hours == 0) return _es ? '$minutes min' : '${minutes}min';
    if (minutes == 0) return '${hours}h';
    return _es ? '${hours}h $minutes min' : '${hours}h ${minutes}min';
  }

  String availableBalance(String amount) =>
      _es ? 'Saldo disponible: \$$amount' : 'Available balance: \$$amount';
  String get fundsTransferDesc => _es
      ? 'Los fondos se transferirán a tu banco en 1-3 días hábiles.'
      : 'Funds will be transferred to your bank within 1-3 business days.';
  String cashOutInitiated(String amount) => _es
      ? '¡Retiro de \$$amount iniciado!'
      : 'Cash out of \$$amount initiated!';
  String cashOutFailed(String e) =>
      _es ? 'Error al retirar: $e' : 'Cash out failed: $e';
  String get confirmCashOut => _es ? 'Confirmar Retiro' : 'Confirm Cash Out';

  // ── Driver Trip History ────────────────────────────────────────────────────
  String get tripHistoryTitle => _es ? 'Historial de Viajes' : 'Trip History';
  String get allFilter => _es ? 'Todos' : 'All';
  String get completedFilter => _es ? 'Completados' : 'Completed';
  String get cancelledFilter => _es ? 'Cancelados' : 'Cancelled';
  String get noTripsFound =>
      _es ? 'No se encontraron viajes' : 'No trips found';
  String get noCompletedTrips =>
      _es ? 'No hay viajes completados' : 'No completed trips yet';
  String get noCancelledTrips =>
      _es ? 'No hay viajes cancelados' : 'No cancelled trips';

  // ── Driver Pending Review ──────────────────────────────────────────────────
  String get applicationUnderReview =>
      _es ? 'Solicitud en Revisión' : 'Application Under Review';
  String get reviewDescription => _es
      ? 'Nuestro equipo está revisando tu solicitud y documentos. Esto normalmente tarda 24–48 horas.'
      : 'Our team is reviewing your application and documents. This typically takes 24–48 hours.';
  String get applicationSubmitted =>
      _es ? 'Solicitud enviada' : 'Application submitted';
  String get allDocsReceived =>
      _es ? 'Todos los documentos recibidos' : 'All documents received';
  String get backgroundCheck =>
      _es ? 'Verificación de antecedentes' : 'Background check';
  String get identityDocsVerified => _es
      ? 'Documentos de identidad verificados'
      : 'Identity documents verified';
  String get finalReview => _es ? 'Revisión final' : 'Final review';
  String get dispatchApprovalPending =>
      _es ? 'Aprobación pendiente' : 'Approval pending';
  String get checkingForUpdates =>
      _es ? 'Verificando actualizaciones...' : 'Checking for updates...';
  String welcomeCruiseInRideTitle(String firstName) => _es
      ? '¡Bienvenido a Cruise in Ride, $firstName!'
      : 'Welcome to Cruise in Ride, $firstName!';
  String get welcomeDriverTeam => _es
      ? 'Bienvenido al equipo de conductores de Cruise. Ya puedes conectarte y empezar a aceptar viajes.'
      : 'Welcome to the Cruise driver team. You can now go online and start accepting rides.';

  // ── Driver post-approval (celebration + first-trip guide) ─────────────────
  String get approvedWelcomeBody => _es
      ? 'Tu cuenta está aprobada: documentos verificados y antecedentes limpios. Ya puedes empezar a ganar.'
      : "Your account is approved: documents verified and background check clear. You're ready to start earning.";
  String get startDriving => _es ? 'Empezar a conducir' : 'Start driving';

  // ── First-GO "You're now online!" intro overlay (2026-10-22) ────────────────
  String get onlineIntroTitle =>
      _es ? '¡Ya estás en línea!' : "You're now online!";
  String onlineIntroSub(int n) => _es
      ? 'Gracias por ser uno de los primeros $n conductores seleccionados para ser parte del comienzo de Cruise in Ride.'
      : 'Thank you for being one of the first $n drivers selected to be part of the beginning of Cruise in Ride.';
  String get onlineIntroB1Title =>
      _es ? 'Estamos comenzando' : 'We Are Getting Started';
  String get onlineIntroB1Body => _es
      ? 'Actualmente estamos en la fase inicial de lanzamiento y nuestro equipo está trabajando para reclutar pasajeros en tu área.'
      : 'We are currently in the initial launch phase and our team is working to recruit passengers in your area.';
  String get onlineIntroB2Title => _es
      ? 'Puede haber pocos o ningún viaje al principio'
      : 'There May Be Few or No Rides at the Beginning';
  String get onlineIntroB2Body => _es
      ? 'Es normal que no haya viajes o muy pocos al inicio. A medida que crezca nuestra comunidad de pasajeros, comenzarás a recibir viajes agendados e inmediatos.'
      : "It's normal that there are no rides or very few rides at the start. As our passenger community grows, you will begin to receive scheduled and instant rides.";
  String get onlineIntroB3Title =>
      _es ? 'Tu paciencia importa' : 'Your Patience Matters';
  String get onlineIntroB3Body => _es
      ? 'Apreciamos de verdad tu paciencia durante esta etapa inicial. Cada conductor es una parte clave de este proyecto.'
      : 'We truly appreciate your patience during this initial stage. Each driver is a key part of this project.';
  String get onlineIntroB4Title =>
      _es ? 'Beneficios exclusivos' : 'Exclusive Benefits';
  String onlineIntroB4Body(int n) => _es
      ? 'Como uno de los primeros $n conductores, tendrás beneficios exclusivos que no estarán disponibles para otros conductores en el futuro.'
      : "As one of the first $n drivers, you will have exclusive benefits that won't be available to other drivers in the future.";
  String get onlineIntroUnderstood => _es ? 'Entendido' : 'I understand';
  String get driverFallback => _es ? 'Conductor' : 'Driver';
  String get addPayoutLaterSnack => _es
      ? 'Puedes agregar tu método de pago más tarde desde el menú'
      : 'You can add your payout method later from the menu';
  String get guideGoOnlineTitle =>
      _es ? 'Conéctate y recibe ofertas' : 'Go online, get trip offers';
  String get guideGoOnlineBody => _es
      ? 'Toca Conectarse en el mapa de tu inicio. Cuando un rider pida un viaje, esta tarjeta aparece con la tarifa, la distancia y el destino — el anillo te da 20 segundos para aceptarla.'
      : 'Tap Go Online on your home map. When a rider requests a trip, this card pops up with the fare, distance and destination — the ring gives you 20 seconds to accept it.';
  String get guideNavigateTitle =>
      _es ? 'Navega a tu manera' : 'Navigate your way';
  String get guideNavigateBody => _es
      ? 'Al tocar Start Trip se abre tu app de mapas preferida con la navegación turno a turno. El mini mapa del viaje sigue tu progreso mientras tanto.'
      : 'Tapping Start Trip opens your preferred maps app with turn-by-turn navigation. The trip mini map keeps tracking your progress in the meantime.';
  String get guideArriveTitle => _es ? 'Llega y recoge' : 'Arrive & pick up';
  String get guideArriveBody => _es
      ? 'Marca Arrived al llegar por el rider y desliza para iniciar el viaje cuando esté en el auto.'
      : "Tap Arrived when you reach the rider, then slide to start the trip once they're in the car.";
  String get guideFinishTitle => _es ? 'Termina y cobra' : 'Finish & get paid';
  String get guideFinishBody => _es
      ? 'Desliza para terminar el viaje al llegar al destino. Tus ganancias se depositan cada lunes, o al instante a tu tarjeta de débito.'
      : 'Slide to finish the trip at the destination. Your earnings pay out every Monday, or instantly to your debit card.';

  // ── First-trip guide: dress code + selfie verification (2026-10-23) ───────
  String get dressVipTitle =>
      _es ? 'Vestimenta VIP requerida' : 'VIP Dress Code Required';
  String get dressStdTitle =>
      _es ? 'Vestimenta requerida' : 'Dress Code Required';
  String get dressBodyVipM => _es
      ? 'Para la categoría VIP, es obligatorio mantener una imagen más elegante y profesional. Usa blazer o saco negro, camisa negra formal, pantalón de vestir negro, cinturón negro y zapatos formales negros. Mantén excelente higiene personal, cabello bien arreglado y una apariencia impecable en todo momento.'
      : 'For the VIP category, maintaining a more elegant, professional image is required. Wear a black blazer or suit jacket, a formal black shirt, black dress pants, a black belt, and formal black shoes. Maintain excellent personal hygiene, well-groomed hair, and an impeccable appearance at all times.';
  String get dressBodyVipF => _es
      ? 'Para la categoría VIP, es obligatorio mantener una imagen más elegante y profesional. Usa blazer o saco negro, blusa elegante negra, pantalón de vestir negro y zapatos formales negros. Mantén excelente higiene personal, cabello bien arreglado y una apariencia impecable en todo momento.'
      : 'For the VIP category, maintaining a more elegant, professional image is required. Wear a black blazer or suit jacket, an elegant black blouse, black dress pants, and formal black shoes. Maintain excellent personal hygiene, well-groomed hair, and an impeccable appearance at all times.';
  String get dressBodyStdM => _es
      ? 'Tu imagen es parte del servicio y de la calificación que recibes de cada pasajero. En cada viaje debes vestir: polo o camisa negra, pantalón de vestir oscuro, cinturón y zapatos limpios. Antes de conectarte, una selfie diaria confirma tu vestimenta — sin ella no puedes recibir viajes.'
      : 'Your image is part of the service and of the rating each passenger gives you. On every trip you must wear: a black polo or shirt, dark dress pants, a belt, and clean shoes. Before going online, a daily selfie confirms your attire — without it you cannot receive rides.';
  String get dressBodyStdF => _es
      ? 'Tu imagen es parte del servicio y de la calificación que recibes de cada pasajera y pasajero. En cada viaje debes vestir: blusa o top negro profesional, pantalón oscuro y calzado cómodo y limpio. Antes de conectarte, una selfie diaria confirma tu vestimenta — sin ella no puedes recibir viajes.'
      : 'Your image is part of the service and of the rating each passenger gives you. On every trip you must wear: a professional black blouse or top, dark pants, and comfortable, clean footwear. Before going online, a daily selfie confirms your attire — without it you cannot receive rides.';
  String get dressChipElegant => _es ? 'Elegante' : 'Elegant';
  String get dressChipProfessional => _es ? 'Profesional' : 'Professional';
  String get dressChipPremium => _es ? 'Premium' : 'Premium';
  String get dressChipCleanM => _es ? 'Limpio' : 'Clean';
  String get dressChipCleanF => _es ? 'Limpia' : 'Clean';
  String get dressChipPresentable => _es ? 'Presentable' : 'Presentable';
  String get dressChipComfortable => _es ? 'Cómoda' : 'Comfortable';
  String get selfieVerifyTitle =>
      _es ? 'Verificación facial' : 'Facial Verification';
  String get selfieBodyStd => _es
      ? 'Para mantener tu cuenta activa, debes tomar una selfie clara de tu rostro y verificar que tengas la vestimenta adecuada y profesional requerida para seguir con las reglas de la app.'
      : "To keep your account active, you must take a clear selfie of your face and verify that you are wearing the proper, professional attire required to keep following the app's rules.";
  String get selfieBodyVip => _es
      ? 'Para mantener tu cuenta activa en la categoría Chofer Profesional VIP, debes tomar una selfie clara de tu rostro y verificar que tengas la vestimenta elegante, adecuada y profesional requerida para seguir con las reglas de la app.'
      : "To keep your account active in the VIP Professional Driver category, you must take a clear selfie of your face and verify that you are wearing the elegant, proper, professional attire required to keep following the app's rules.";
  String get selfieChipFaceVisible =>
      _es ? 'Rostro visible y claro' : 'Face visible and clear';
  String get selfieChipDressStd =>
      _es ? 'Vestimenta profesional adecuada' : 'Proper professional attire';
  String get selfieChipDressVip =>
      _es ? 'Vestimenta VIP profesional' : 'Professional VIP attire';
  String get selfieChipLighting => _es ? 'Buena iluminación' : 'Good lighting';
  String get selfieChipNoGlasses =>
      _es ? 'Sin gafas ni filtros' : 'No glasses or filters';

  // ── Notifications Screen ───────────────────────────────────────────────────
  String get helpUsKeepInformed =>
      _es ? 'Ayúdanos a mantenerte informado' : 'Help us keep you\ninformed';
  String get allowNotifsDescription => _es
      ? 'Permite notificaciones para recibir actualizaciones de viajes en tiempo real e información útil sobre tu cuenta'
      : 'Allow notifications to get real-time ride\nupdates and helpful information about your\naccount';
  String get allowBtn => _es ? 'Permitir' : 'Allow';

  // ── Scheduled Rides ────────────────────────────────────────────────────────
  String get noScheduledRides =>
      _es ? 'Sin Viajes Programados' : 'No Scheduled Rides';
  String get scheduleFromHome => _es
      ? 'Programa un viaje desde la pantalla principal\ny aparecerá aquí'
      : 'Schedule a ride from the home screen\nand it will appear here';
  String get scheduleARide => _es ? 'Programar un Viaje' : 'Schedule a Ride';
  String get cancelRideBtn => _es ? 'Cancelar Viaje' : 'Cancel Ride';
  String failedToCancel(String e) =>
      _es ? 'Error al cancelar: $e' : 'Failed to cancel: $e';

  // ── Chat Screen ────────────────────────────────────────────────────────────
  String get cruiseSupport => _es ? 'Soporte Cruise' : 'Cruise Support';
  String get online => _es ? 'En línea' : 'Online';
  String get activeNow => _es ? 'Activo ahora' : 'Active now';
  String get chatWelcome => _es
      ? '¡Hola! ¿Cómo podemos ayudarte hoy?'
      : 'Hi! How can we help you today?';
  String get describeIssue =>
      _es ? 'Describe tu problema...' : 'Describe your issue...';
  String get typing => _es ? 'escribiendo...' : 'typing...';

  // ── Inbox Screen ───────────────────────────────────────────────────────────
  String get welcomeToCruise =>
      _es ? '¡Bienvenido a Cruise!' : 'Welcome to Cruise!';
  String get welcomePromo => _es
      ? 'Disfruta 15% de descuento en tus primeros 3 viajes. Usa el código CRUISE15.'
      : 'Enjoy 15% off your first 3 rides. Use code CRUISE15.';
  String get justNow => _es ? 'Ahora mismo' : 'Just now';
  String get noNotifications => _es ? 'Sin notificaciones' : 'No notifications';
  String get allCaughtUp => _es ? '¡Estás al día!' : "You're all caught up!";
  String get markAllRead => _es ? 'Marcar todo como leído' : 'Mark all read';
  String get noMessagesYet => _es ? 'Aún no hay mensajes' : 'No messages yet';
  String get messagesWillAppear => _es
      ? 'Los mensajes de tus conductores y el soporte de Cruise aparecerán aquí.'
      : 'Messages from your drivers and Cruise support will appear here.';

  // ── Map Picker Screen ──────────────────────────────────────────────────────
  String get moveMapToPickLocation => _es
      ? 'Mueve el mapa para elegir una ubicación'
      : 'Move the map to pick a location';
  String get findingAddress =>
      _es ? 'Buscando dirección...' : 'Finding address...';
  String get confirmLocation =>
      _es ? 'Confirmar ubicación' : 'Confirm Location';
  String get confirmPickupLocation =>
      _es ? 'Confirmar punto de recogida' : 'Confirm Pickup Location';
  String get confirmDropoffLocation =>
      _es ? 'Confirmar destino' : 'Confirm Dropoff Location';
  String get setPickupOnMap => _es
      ? 'Mueve el mapa para elegir recogida'
      : 'Move map to set pickup location';
  String get setDropoffOnMap => _es
      ? 'Mueve el mapa para elegir destino'
      : 'Move map to set dropoff location';

  // ── Payment Method Screen ──────────────────────────────────────────────────
  String get howWouldYouLikeToPay =>
      _es ? '¿Cómo deseas\npagar?' : 'How would you like\nto pay?';
  String get chargedAfterRide => _es
      ? 'Solo se te cobrará después del viaje.'
      : "You'll only be charged after the ride.";
  String get paymentRetryInfo => _es
      ? 'Si hay algún problema con tu pago, reintentaremos con otros métodos de respaldo en tu cuenta.'
      : "If there's ever a problem with your payment, we'll retry with other backup payment methods in your account so you can continue using Cruise.";
  String get setUpLater => _es ? 'Configurar después' : 'Set up later';
  String get notNow => _es ? 'Ahora no' : 'Not now';
  String get confirmGooglePay =>
      _es ? 'Confirmar Google Pay' : 'Confirm Google Pay';
  String get googlePayPrompt => _es
      ? 'Toca el botón de abajo para confirmar Google Pay para los viajes de Cruise.'
      : 'Tap the button below to confirm Google Pay for Cruise rides.';
  String get accountVerification =>
      _es ? 'Verificación de cuenta' : 'Account verification';
  String get googlePayLinked => _es
      ? 'Google Pay vinculado exitosamente'
      : 'Google Pay linked successfully';
  String get applePayLinked => _es
      ? 'Apple Pay vinculado exitosamente'
      : 'Apple Pay linked successfully';
  String get googlePayNotSetUp => _es
      ? 'Google Pay no está configurado en este dispositivo'
      : 'Google Pay not set up on this device';
  String get applePayNotSetUp => _es
      ? 'Apple Pay no está configurado en este dispositivo'
      : 'Apple Pay not set up on this device';
  String get cruiseCashActivated =>
      _es ? 'Cruise Cash activado' : 'Cruise Cash activated';
  String get paypalLinked =>
      _es ? 'PayPal vinculado exitosamente' : 'PayPal linked successfully';

  // ── Promo Code Screen ──────────────────────────────────────────────────────
  String get promotions => _es ? 'Promociones' : 'Promotions';
  String get havePromoCode =>
      _es ? '¿Tienes un código de promoción?' : 'Have a promo code?';
  String get enterCode => _es ? 'Ingresar código' : 'Enter code';
  String get availablePromos => _es ? 'Promos disponibles' : 'Available Promos';
  String get noPromosAvailable =>
      _es ? 'No hay promos disponibles' : 'No promos available';
  String get couldNotValidatePromo => _es
      ? 'No se pudo validar el código de promo'
      : 'Could not validate promo code';
  String get used => _es ? 'Usado' : 'Used';
  String get expired => _es ? 'Vencido' : 'Expired';
  String expiresInDays(int days) => _es
      ? 'Vence en $days ${days == 1 ? 'día' : 'días'}'
      : 'Expires in $days day${days == 1 ? '' : 's'}';
  String get free => _es ? 'Gratis' : 'Free';
  String get promotionsAutoApplied => _es
      ? 'Tus promociones asignadas se aplican automáticamente.'
      : 'Your assigned promotions are applied automatically.';
  String get promotionsLoadError => _es
      ? 'No se pudieron cargar tus promociones.'
      : 'Could not load your promotions.';
  String get promotionActive => _es ? 'Activa' : 'Active';
  String get promotionRevoked => _es ? 'Revocada' : 'Revoked';
  String promotionUsesRemaining(int remaining, int total) => _es
      ? '$remaining de $total usos restantes'
      : '$remaining of $total uses left';
  String promotionMaxMiles(String miles) =>
      _es ? 'Hasta $miles mi' : 'Up to $miles mi';
  String promotionFallbackPercent(int percent) =>
      _es ? 'Luego $percent% de descuento' : 'Then $percent% off';
  String promotionTiers(String tiers) =>
      _es ? 'Categorías: $tiers' : 'Ride types: $tiers';
  String promotionValidity(String dates) =>
      _es ? 'Vigencia: $dates' : 'Valid: $dates';
  String get promotionNoExpiry =>
      _es ? 'Sin fecha de vencimiento' : 'No expiration date';
  String get quoteRefreshRequired => _es
      ? 'Los precios cambiaron o vencieron. Revisa el nuevo precio e inténtalo de nuevo.'
      : 'Prices changed or expired. Review the refreshed price and try again.';

  // ── Account Deactivated Screen ─────────────────────────────────────────────
  String get accountDeactivatedMsg => _es
      ? 'Tu cuenta ha sido desactivada. Por favor contacta soporte para más información.'
      : 'Your account has been deactivated. Please contact support for more information.';

  // ── Terms & Conditions Screen ──────────────────────────────────────────────
  String get termsAndConditions =>
      _es ? 'Términos y Condiciones' : 'Terms & Conditions';

  // ── Driver Inbox Screen ────────────────────────────────────────────────────
  String get alertsTab => _es ? 'Alertas' : 'Alerts';
  String get updatesTab => _es ? 'Actualizaciones' : 'Updates';
  String get dealsTab => _es ? 'Ofertas' : 'Deals';
  String get noMessages => _es ? 'Sin mensajes' : 'No messages';

  // ── Driver Profile Photo Screen ────────────────────────────────────────────
  String get uploadProfilePhoto =>
      _es ? 'Subir Foto de Perfil' : 'Upload Profile Photo';
  String get profilePhotoInstructions => _es
      ? 'Los pasajeros verán esta foto cuando aceptes su viaje. Asegúrate de que sea una foto clara de tu rostro.'
      : "Riders will see this photo when you accept their trip. Make sure it's a clear photo of your face.";
  String get tapToAdd => _es ? 'Toca para agregar' : 'Tap to add';
  String uploadFailed(String e) =>
      _es ? 'Error al subir: $e' : 'Upload failed: $e';

  // ── Driver Documents Screen ────────────────────────────────────────────────
  String get documentsTitle => _es ? 'Documentos' : 'Documents';
  String get documentStatus => _es ? 'Estado de documentos' : 'Document Status';
  String docsApproved(int approved, int total) => _es
      ? '$approved de $total documentos aprobados'
      : '$approved of $total documents approved';
  String get uploadNewDocument =>
      _es ? 'Subir nuevo documento' : 'Upload New Document';
  String get primaryVehicle => _es ? 'Vehículo principal' : 'Primary Vehicle';
  String get viewIssue => _es ? 'VER PROBLEMA' : 'VIEW ISSUE';
  String get licensePlateNumber =>
      _es ? 'Número de placa' : 'License Plate Number';
  String get licensePlateIntro => _es
      ? 'Ingresa el número de placa de tu vehículo para seguir recibiendo viajes.'
      : 'Please provide your license plate number in order to continue '
          'receiving rides.';
  String get confirmLicensePlate =>
      _es ? 'Confirmar número de placa' : 'Confirm license plate number';
  String get stateLabel => _es ? 'Estado' : 'State';
  String get platesDoNotMatch => _es
      ? 'Los dos números de placa no coinciden'
      : 'The two plate numbers do not match';
  String get plateChangeWarning => _es
      ? 'Si cambias la placa tendrás que subir la registración otra vez y '
          'esperar la aprobación. No podrás ponerte en línea mientras tanto.'
      : 'Changing your plate means uploading your registration again and '
          'waiting for approval. You will not be able to go online until then.';
  String get plateSaved => _es ? 'Placa actualizada' : 'License plate updated';
  String get plateChangePendingTitle =>
      _es ? 'Esperando aprobación de la placa' : 'Plate change under review';
  String get plateChangePendingBody => _es
      ? 'Cambiaste la placa. Sube la registración nueva y espera a que la '
          'aprueben para volver a estar en línea.'
      : 'You changed your plate. Upload the new registration and wait for it '
          'to be approved before going online again.';
  String get docsActionNeeded => _es ? 'Falta por hacer' : 'Action needed';
  String get docsSubmitted => _es ? 'Entregados' : 'Completed';
  String docsItemCount(int n) => _es
      ? (n == 1 ? '1 punto' : '$n puntos')
      : (n == 1 ? '1 item' : '$n items');
  String get approved => _es ? 'Aprobado' : 'Approved';
  String get pending => _es ? 'Pendiente' : 'Pending';
  String get driverMapLoading => _es ? 'Cargando el mapa…' : 'Loading map…';
  String get driverMapLocating =>
      _es ? 'Buscando tu ubicación' : 'Getting your location';
  String get nextAutoPayout => _es ? 'Próximo pago automático' : 'Next auto-payout';
  String get uploadBtn => _es ? 'Subir' : 'Upload';
  String get rejected => _es ? 'Rechazado' : 'Rejected';
  String get notUploadedYet => _es ? 'Aún no subido' : 'Not uploaded yet';
  String expiresDate(String date) => _es ? 'Vence: $date' : 'Expires: $date';
  String get uploadDocument => _es ? 'Subir documento' : 'Upload Document';
  String get uploadingDocument =>
      _es ? 'Subiendo documento...' : 'Uploading document...';
  String get documentUploadedSuccessfully => _es
      ? '¡Documento subido exitosamente!'
      : 'Document uploaded successfully!';
  String get driversLicenseTitle =>
      _es ? 'Licencia de conducir' : "Driver's License";
  String get vehicleInsuranceTitle =>
      _es ? 'Seguro del vehículo' : 'Vehicle Insurance';
  String get vehicleRegistrationTitle =>
      _es ? 'Registro del vehículo' : 'Vehicle Registration';
  String get backgroundCheckTitle =>
      _es ? 'Verificación de antecedentes' : 'Background Check';
  String get profilePhotoTitle => _es ? 'Foto de perfil' : 'Profile Photo';
  String get vehiclePhotosTitle =>
      _es ? 'Fotos del vehículo' : 'Vehicle Photos';
  String get documentNumberLabel => _es ? 'Número de documento' : 'Document #';
  String get expiryDetailLabel => _es ? 'Vencimiento' : 'Expiry';
  String get uploadedLabel => _es ? 'Subido' : 'Uploaded';
  String get statusLabel => _es ? 'Estado' : 'Status';
  String get updateBtn => _es ? 'Actualizar' : 'Update';
  String get allDocumentsComplete => _es
      ? '¡Todos los documentos están al día!'
      : 'All documents are up to date!';
  String get documentNeedsUpdate =>
      _es ? 'Necesita actualización' : 'Needs update';
  String get documentExpiringSoon => _es ? 'Se vence pronto' : 'Expiring soon';
  String get documentExpired => _es ? 'Documento vencido' : 'Document expired';
  String get docsAllSetTitle =>
      _es ? 'Listo para manejar' : "You're all set to drive";
  String get docsAllSetSubtitle =>
      _es ? 'Bien. A rodar.' : "Nice. Let's hit the road.";
  String get docsTodoSubtitle => _es
      ? 'Sube lo que le falta a este vehículo.'
      : 'Upload what this vehicle is still missing.';
  String get docsOnFile => _es ? 'En archivo' : 'On file';
  String get docsFaceBiometrics => _es ? 'Biometría facial' : 'Face Biometrics';
  String get docsCarInsurance => _es ? 'Seguro del auto' : 'Car Insurance';
  String get docsCarRegistration =>
      _es ? 'Registro del auto' : 'Car Registration';
  String get docsVehicleInspectionTitle =>
      _es ? 'Inspección del vehículo' : 'Vehicle Inspection';

  // ── Driver Vehicle Screen ──────────────────────────────────────────────────
  String get vehicleTitle => _es ? 'Vehículo' : 'Vehicle';
  String get vehicleInfoUpdated =>
      _es ? 'Información del vehículo actualizada' : 'Vehicle info updated';
  String failedToSave(String e) =>
      _es ? 'Error al guardar: $e' : 'Failed to save: $e';
  String get vehicleInspectionValid =>
      _es ? 'Inspección del vehículo válida' : 'Vehicle inspection valid';
  String get inspectionExpired =>
      _es ? 'Inspección vencida' : 'Inspection expired';
  String get nextInspectionDue => _es
      ? 'Próxima inspección: Mar 15, 2025'
      : 'Next inspection due: Mar 15, 2025';
  String get scheduleNewInspection => _es
      ? 'Por favor programa una nueva inspección'
      : 'Please schedule a new inspection';
  String get makeLabel => _es ? 'Marca' : 'Make';
  String get modelLabel => _es ? 'Modelo' : 'Model';
  String get yearLabel => _es ? 'Año' : 'Year';
  String get colorLabel => _es ? 'Color' : 'Color';
  String get vinLabel => _es ? 'VIN' : 'VIN';
  String get typeLabel => _es ? 'Tipo' : 'Type';

  // ── Driver Scheduled Trips Screen ─────────────────────────────────────────
  String get upcomingTrips => _es ? 'Próximos viajes' : 'Upcoming Rides';
  String get noUpcomingRides =>
      _es ? 'Sin viajes próximos' : 'No Upcoming Rides';
  String get scheduledRidesAssigned => _es
      ? 'Los viajes programados asignados a ti\naparecerán aquí'
      : 'Scheduled rides assigned to you\nwill appear here';
  String get notLoggedIn => _es ? 'No has iniciado sesión' : 'Not logged in';
  String get navigateToPickup =>
      _es ? 'Navegar al punto de recogida' : 'Navigate to Pickup';
  String get pickupCoordinatesNotAvailable => _es
      ? 'Coordenadas de recogida no disponibles'
      : 'Pickup coordinates not available';

  // ── Payout Methods Screen ──────────────────────────────────────────────────
  String get payoutMethodsTitle => _es ? 'Métodos de pago' : 'Payout methods';
  String get instantCashout => _es ? 'Retiro instantáneo' : 'Instant cashout';
  String get plaidDescription => _es
      ? 'Vincula tu banco o tarjeta de débito a través de Plaid para pagos instantáneos. Retira en cualquier momento.'
      : 'Link your bank or debit card via Plaid for instant payouts. Cash out anytime.';
  String get linkedAccounts => _es ? 'Cuentas vinculadas' : 'Linked accounts';
  String get plaidSecurityNote => _es
      ? 'Protegido por Stripe — cifrado bancario. Tus datos están seguros.'
      : 'Secured by Stripe — bank-level encryption. Your data is safe.';
  String get noPayoutMethods =>
      _es ? 'Sin métodos de pago' : 'No payout methods';
  String get connectBankPrompt => _es
      ? 'Conecta tu cuenta bancaria con Stripe\npara retiros instantáneos'
      : 'Connect your bank account with Stripe\nfor instant cashouts';
  String get poweredByPlaid => _es ? 'Powered by Stripe' : 'Powered by Stripe';
  String get defaultLabel => _es ? 'Predeterminado' : 'Default';
  String get bankTransfer => _es ? 'Transferencia bancaria' : 'Bank transfer';
  String get connecting => _es ? 'Conectando...' : 'Connecting...';
  String get connectBankAccount =>
      _es ? 'Conectar cuenta bancaria' : 'Connect bank account';
  String get addDebitCard =>
      _es ? 'Agregar tarjeta de débito' : 'Add debit card';
  String get linkBankAccount =>
      _es ? 'Vincular cuenta bancaria' : 'Link bank account';
  String get enterBankDetails => _es
      ? 'Ingresa los datos de tu banco para habilitar retiros.'
      : 'Enter your bank details to enable cashouts.';
  String get checking => _es ? 'Cheques' : 'Checking';
  String get savings => _es ? 'Ahorros' : 'Savings';
  String get bankName => _es ? 'Nombre del banco' : 'Bank name';
  String get routingNumber => _es ? 'Número de ruta' : 'Routing number';
  String get accountNumber => _es ? 'Número de cuenta' : 'Account number';
  String get bankNameHint =>
      _es ? 'ej. Chase, Bank of America' : 'e.g. Chase, Bank of America';
  String get routingNumberHint =>
      _es ? 'Número de ruta de 9 dígitos' : '9-digit routing number';
  String get accountNumberHint =>
      _es ? 'Tu número de cuenta' : 'Your account number';
  String get infoEncrypted => _es
      ? 'Tu información está cifrada y segura'
      : 'Your information is encrypted and secure';
  String get linkAccountBtn => _es ? 'Vincular cuenta' : 'Link account';
  String get addCardPrompt => _es
      ? 'Agrega tu tarjeta de débito para retiros instantáneos.'
      : 'Add your debit card for instant cashouts.';
  String get cardNumber => _es ? 'Número de tarjeta' : 'Card number';
  String get cardholderName => _es ? 'Nombre del titular' : 'Cardholder name';
  String get expiryLabel => _es ? 'Vencimiento' : 'Expiry';
  String get cardNumberHint => '1234 5678 9012 3456';
  String get nameOnCardHint => _es ? 'Nombre en la tarjeta' : 'Name on card';
  String get expiryHint => 'MM/YY';
  String get instantCashoutDebit => _es
      ? 'Retiro instantáneo disponible con tarjetas de débito'
      : 'Instant cashout available with debit cards';
  String get addCard => _es ? 'Agregar tarjeta' : 'Add card';
  String get addDebitCreditCard =>
      _es ? 'Agregar tarjeta de débito/crédito' : 'Add Debit/Credit Card';
  // Payment bottom sheet (Uber-style picker, 2026-08-04)
  String get moreOptions => _es ? 'Más opciones' : 'More options';
  // Driver trip screen: arrived, rider not aboard yet (2026-08-05).
  String get waitingForYourRider =>
      _es ? 'Esperando a tu pasajero…' : 'Waiting for your rider…';

  // Multi-stop v1 (2026-08-05)
  String get addStopLabel => _es ? 'Agregar parada' : 'Add stop';
  String get addStopHint =>
      _es ? 'Escribe la dirección de tu parada' : 'Type your stop address';
  String get newDestinationHint =>
      _es ? 'Escribe tu nuevo destino' : 'Type your new destination';
  String get areYouSureTitle => _es ? '¿Estás seguro?' : 'Are you sure?';
  String stopExtraCharge(String amount) => _es
      ? 'Se debitará un extra de $amount de tu método de pago al agregar esta parada.'
      : 'An extra $amount will be charged to your payment method for this stop.';
  String destChargeUp(String amount) => _es
      ? 'Tu tarifa subirá $amount con el nuevo destino.'
      : 'Your fare will go up by $amount with the new destination.';
  String destChargeDown(String amount) => _es
      ? 'Tu tarifa bajará $amount con el nuevo destino.'
      : 'Your fare will go down by $amount with the new destination.';
  String get stopAddedToast =>
      _es ? 'Parada agregada al viaje' : 'Stop added to your trip';
  String get destinationChangedToast =>
      _es ? 'Destino actualizado' : 'Destination updated';
  String get newStopBanner => _es ? 'Nueva parada' : 'New stop';
  String get destinationChangedBanner =>
      _es ? 'Destino cambiado' : 'Destination changed';
  String get stopLabelShort => _es ? 'PARADA' : 'STOP';
  String get routeChangeFailed => _es
      ? 'No se pudo actualizar la ruta. Intenta de nuevo.'
      : 'Could not update the route. Try again.';
  // Fase 2: the driver proposes, the rider confirms and pays.
  String get driverProposesStop => _es
      ? 'Tu driver propone agregar una parada'
      : 'Your driver proposes adding a stop';
  String get driverProposesDestination => _es
      ? 'Tu driver propone un nuevo destino'
      : 'Your driver proposes a new destination';
  // (decline ya existe más arriba — se reutiliza)
  String get proposalSentToRider => _es
      ? 'Propuesta enviada — esperando confirmación del rider'
      : 'Proposal sent — waiting for your rider to confirm';
  String get riderDeclinedProposal =>
      _es ? 'El rider no aceptó el cambio' : 'The rider declined the change';
  String get riderConfirmsAndPays => _es
      ? 'El rider confirma y paga el ajuste'
      : 'Your rider confirms and pays the adjustment';
  // Selected vehicle card when the tier has nobody nearby.
  String get noDriversNearArea =>
      _es ? 'No hay drivers cerca de tu área' : 'No drivers near your area';
  // Selected vehicle card in scheduled/airport mode — the ride is in the
  // future, so the wait-time line becomes a reservation note instead.
  String get availableToReserve =>
      _es ? 'Disponible para reservar' : 'Available to reserve';
  // Brand names — stay in English in both languages, like "Cruise Cash".
  String get cruiseBalance => 'Cruise Balance';
  String get cardEntryMobileOnly => _es
      ? 'La captura segura de tarjeta está disponible en la app móvil (iOS / Android).'
      : 'Secure card entry is available in the mobile app (iOS / Android).';
  String get bankLinkMobileOnly => _es
      ? 'La vinculación bancaria está disponible en la app móvil (iOS / Android).'
      : 'Bank linking is available in the mobile app (iOS / Android).';
  String get debitCardAdded => _es
      ? 'Tarjeta de débito agregada — retiro instantáneo habilitado'
      : 'Debit card added — instant cashout enabled';
  String get bankAccountLinked =>
      _es ? 'Cuenta bancaria vinculada' : 'Bank account linked';
  String get bankNeedsVerification => _es
      ? 'Tu banco necesita verificación antes de poder usarse. Stripe te enviará dos micro-depósitos; vuelve a vincularlo cuando los recibas.'
      : 'Your bank needs verification before it can be used. Stripe will send two microdeposits — link it again once they arrive.';
  String get failedToAddMethod =>
      _es ? 'Error al agregar método' : 'Failed to add method';
  String get removePayoutMethod =>
      _es ? '¿Eliminar método de pago?' : 'Remove payout method?';
  String confirmRemoveMethod(String name) => _es
      ? '¿Seguro que deseas eliminar "$name"?'
      : 'Are you sure you want to remove "$name"?';

  // ── Airport Terminal Sheet ─────────────────────────────────────────────────
  String get selectAirport => _es ? 'Seleccionar aeropuerto' : 'Select Airport';
  String get selectTerminal => _es ? 'Seleccionar terminal' : 'Select Terminal';
  String get confirmDetails => _es ? 'Confirmar detalles' : 'Confirm Details';
  String get searchAnyAirport =>
      _es ? 'Buscar cualquier aeropuerto...' : 'Search any airport...';
  String get moreAirports => _es ? 'Más aeropuertos' : 'More airports';
  String get noAirportsFound =>
      _es ? 'No se encontraron aeropuertos' : 'No airports found';
  String terminalsCount(int n) => _es ? '$n terminales' : '$n terminals';
  String get terminalLabel => _es ? 'Terminal' : 'Terminal';
  String get pickupZone => _es ? 'Zona de recogida' : 'Pickup Zone';
  String get mainTerminal => _es ? 'Terminal principal' : 'Main Terminal';
  String get arrivalsRideshare => _es
      ? 'Llegadas - Recogida de viajes compartidos'
      : 'Arrivals - Rideshare Pickup';
  String get airportRideTitle => _es ? 'Viaje al Aeropuerto' : 'Airport Ride';
  String get takeMeToAirport =>
      _es ? 'Llévame AL aeropuerto' : 'Take me TO the airport';
  String get flyingOutSubtitle =>
      _es ? 'Voy a tomar un vuelo' : 'I\'m flying out';
  String get pickMeUpFromAirport =>
      _es ? 'Recógeme EN el aeropuerto' : 'Pick me up FROM the airport';
  String get justLandedSubtitle => _es ? 'Acabo de aterrizar' : 'I just landed';
  String get selectYourAirline =>
      _es ? 'Selecciona tu aerolínea' : 'Select Your Airline';
  String get whichAirlineFlying =>
      _es ? '¿Con qué aerolínea vuelas?' : 'Which airline are you flying?';
  String get terminalAutoSelectedLabel =>
      _es ? 'auto-seleccionada' : 'auto-selected';
  String get selectTerminalAndDoor =>
      _es ? 'Terminal y Puerta de Llegada' : 'Select Terminal & Door';
  String get whichTerminalArrived =>
      _es ? '¿En qué terminal llegaste?' : 'Which terminal did you arrive at?';
  String get selectArrivalDoor =>
      _es ? 'Selecciona tu puerta de llegada' : 'Select Your Arrival Door';
  String get confirmAirportDropOff =>
      _es ? 'Confirmar Bajada en Aeropuerto' : 'Confirm Airport Drop-Off';
  String get confirmAirportPickupBtn =>
      _es ? 'Confirmar Recogida en Aeropuerto' : 'Confirm Airport Pickup';
  String get flightNumberRequiredLabel =>
      _es ? 'Número de Vuelo (requerido)' : 'Flight Number (required)';
  String get flightNumberRequiredError => _es
      ? 'Número de vuelo requerido — el conductor rastreará retrasos'
      : 'Flight number required — driver will track delays';
  String get driverWillDropAtDepartures => _es
      ? 'Tu conductor te dejará en el nivel de salidas'
      : 'Your driver will drop you at the departures level';
  String get driverWillWaitAtDoor => _es
      ? 'Tu conductor te esperará en la puerta de llegadas'
      : 'Your driver will wait for you at the arrival door';
  String get airlineLabel => _es ? 'Aerolínea' : 'Airline';
  String get arrivalDoorLabel => _es ? 'Puerta de Llegada' : 'Arrival Door';
  String get stepDirection => _es ? 'Dirección' : 'Direction';
  String get stepAirport => _es ? 'Aeropuerto' : 'Airport';
  String get stepDetails => _es ? 'Detalles' : 'Details';
  String get stepConfirm => _es ? 'Confirmar' : 'Confirm';

  // ── Pickup/Dropoff Search Screen ───────────────────────────────────────────
  String get pickupLocationHint =>
      _es ? 'Lugar de recogida' : 'Pickup location';
  String get whereToHint => _es ? '¿A dónde vas?' : 'Where to?';
  String setAddressTitle(String place) =>
      _es ? 'Establecer dirección de $place' : 'Set $place address';

  // ── Ride Request / Schedule Booking Screens ────────────────────────────────
  String get nowLabel => _es ? 'Ahora' : 'Now';
  String get scheduleLabel => _es ? 'Programar' : 'Schedule';
  /// A tier with nobody nearby is booked for later (owner 2026-11-03).
  String get tierNoDriversReserve =>
      _es ? 'Sin conductores cerca · Reserva' : 'No drivers nearby · Schedule';
  String get tierNoDriversPickTime => _es
      ? 'Sin conductores cerca · elige día y hora'
      : 'No drivers nearby · pick a day and time';
  // Matches the Shopify widget's step 3 heading
  // (vipRide__pricesTitle in 005_09-28-46_260627b.liquid).
  String get chooseARide => _es ? 'Elige un vehículo' : 'Choose a vehicle';
  // Choose-a-vehicle sheet redesign (2026-08-22): compact tier rows show
  // the wait as "in 5 min", and the expanded card falls back to these when
  // a tier carries no description of its own.
  String inMinEta(int min) => _es ? 'en $min min' : 'in $min min';
  String get tierDescCompact => _es
      ? 'El viaje accesible de todos los días'
      : 'The affordable everyday ride';
  String get tierDescStandard =>
      _es ? 'Más espacio, mismo buen precio' : 'Extra room, same fair price';
  String get tierDescPremium =>
      _es ? 'Un mejor viaje, garantizado' : 'A nicer ride, guaranteed';
  String get tierDescBlack => _es
      ? 'Lujo total, chofer profesional'
      : 'Full luxury, professional driver';
  String get tierDescElectricPro => _es
      ? 'Eléctrico • Cero emisiones • Viaje silencioso'
      : 'Electric • Zero emissions • Silent ride';

  // "Meet {tier}" detail sheet (2026-08-25, Lyft-style): tagline + three
  // benefit bullets per tier. The tier NAME itself is a brand word and
  // stays as-is in both languages.
  String tierMeetTitle(String tier) => _es ? 'Conoce $tier' : 'Meet $tier';
  String get tierTaglineCompact => _es
      ? 'El viaje accesible de todos los días'
      : 'The affordable everyday ride';
  String get tierTaglineStandard =>
      _es ? 'Más espacio, mismo buen precio' : 'Extra room, same fair price';
  String get tierTaglinePremium =>
      _es ? 'Un viaje más nuevo y espacioso' : 'A newer, roomier ride';
  String get tierTaglineBlack => _es
      ? 'Lujo total, chofer profesional'
      : 'Full luxury, professional driver';
  String get tierBulletCompact1 => _es
      ? 'Carros de todos los días como Toyota Camry o Honda Accord'
      : 'Everyday cars like Toyota Camry or Honda Accord';
  String get tierBulletCompact2 =>
      _es ? 'Nuestra tarifa más accesible' : 'Our most affordable fare';
  String get tierBulletCompact3 => _es ? 'Hasta 4 pasajeros' : 'Up to 4 riders';
  String get tierBulletStandard1 => _es
      ? 'Carros medianos con más espacio como Ford Fusion'
      : 'Midsize cars with extra room like Ford Fusion';
  String get tierBulletStandard2 => _es
      ? 'Más espacio para estirar las piernas'
      : 'More legroom to stretch out';
  String get tierBulletStandard3 =>
      _es ? 'Conductores mejor calificados' : 'Top-rated drivers';
  String get tierBulletPremium1 => _es
      ? 'SUVs nuevos como Toyota RAV4 o Tesla Model Y'
      : 'Newer SUVs like Toyota RAV4 or Tesla Model Y';
  String get tierBulletPremium2 => _es
      ? 'Más espacio para pasajeros y equipaje'
      : 'More room for riders and bags';
  String get tierBulletPremium3 => _es
      ? 'Conductores experimentados y mejor calificados'
      : 'Experienced, top-rated drivers';
  String get tierBulletBlack1 => _es
      ? 'SUVs de lujo como Chevy Suburban o Cadillac Escalade'
      : 'Luxury SUVs like Chevy Suburban or Cadillac Escalade';
  String get tierBulletBlack2 => _es
      ? 'Experiencia premium de principio a fin'
      : 'A premium experience end to end';
  String get tierBulletBlack3 => _es
      ? 'Choferes profesionales mejor calificados'
      : 'Professional, top-rated drivers';
  String get tierTaglineElectricPro => _es
      ? 'Eléctrico, silencioso y cero emisiones'
      : 'Electric, silent and zero-emission';
  String get tierBulletElectricPro1 => _es
      ? 'Carros eléctricos como Tesla Model Y o Mustang Mach-E'
      : 'Electric cars like Tesla Model Y or Mustang Mach-E';
  String get tierBulletElectricPro2 =>
      _es ? 'Viaje silencioso y suave' : 'A silent, smooth ride';
  String get tierBulletElectricPro3 => _es
      ? 'Cero emisiones, hasta 5 pasajeros'
      : 'Zero emissions, up to 5 riders';
  String get bestBadge => _es ? 'MEJOR' : 'BEST';
  String get premiumBadge => 'PREMIUM';
  String get economyBadge => _es ? 'CONFORT' : 'COMFORT';
  String get comfortBadge => 'COMFORT';
  String get requestRideBtn => _es ? 'Solicitar viaje' : 'Request Ride';
  String get lookingForRide => _es ? 'Buscando conductor' : 'Looking for ride';
  String get paymentDeclined => _es ? 'Pago rechazado' : 'Payment Declined';
  String get noPaymentMethod =>
      _es ? 'Sin método de pago' : 'No payment method';
  String get cardNotValid => _es ? 'Tarjeta no válida' : 'Card not valid';
  String get pleaseAddPaymentMethod => _es
      ? 'Por favor agrega un método de pago antes de solicitar un viaje.'
      : 'Please add a payment method before requesting a ride.';
  String get cardCouldNotBeVerified => _es
      ? 'Tu tarjeta guardada no pudo ser verificada. Por favor actualiza tu tarjeta e intenta de nuevo.'
      : 'Your saved card could not be verified. Please update your card and try again.';
  String get paymentMethodDeclined => _es
      ? 'Tu método de pago fue rechazado. Prueba un método diferente o actualiza los datos de tu tarjeta.'
      : 'Your payment method was declined. Please try a different payment method or update your card details.';
  String get rideScheduledSuccessfully =>
      _es ? '¡Viaje programado exitosamente!' : 'Ride scheduled successfully!';
  String failedToScheduleRide(String e) =>
      _es ? 'Error al programar viaje: $e' : 'Failed to schedule ride: $e';
  String get enterBothPickupAndDestination =>
      _es ? 'Ingresa recogida y destino' : 'Enter both pickup and destination';
  String get pleaseAddPaymentFirst => _es
      ? 'Por favor agrega un método de pago primero'
      : 'Please add a payment method first';

  // ── Driver Online Screen ───────────────────────────────────────────────────
  String get seeEarningsTrends =>
      _es ? 'Ver tendencias de ganancias' : 'See Earnings Trends';
  String get seeUpcomingPromotions =>
      _es ? 'Ver próximas promociones' : 'See upcoming promotions';
  String get seeDrivingTime =>
      _es ? 'Ver tiempo de manejo' : 'See driving time';
  String ridesAvailable(int n) => _es
      ? '$n ${n == 1 ? 'Viaje' : 'Viajes'} disponible${n == 1 ? '' : 's'}'
      : '$n Ride${n == 1 ? '' : 's'} Available';
  String get rerouting => _es ? 'Recalculando...' : 'Rerouting...';
  String get offRoute => _es ? 'Fuera de ruta' : 'Off route';
  String get routeOverview => _es ? 'RESUMEN DE RUTA' : 'ROUTE OVERVIEW';
  String get yourLocation => _es ? 'Tu ubicación' : 'Your Location';
  String get yourLiveLocation =>
      _es ? 'Tu ubicación en vivo' : 'Your live location';
  String get simulateArrival => _es ? 'Simular llegada' : 'Simulate arrival';
  String get submit => _es ? 'Enviar' : 'Submit';
  String get confirmPayment => _es ? 'Confirmar pago' : 'Confirm Payment';
  String get payNow => _es ? 'Pagar ahora' : 'Pay Now';
  String get currentPosition => _es ? 'Posición actual' : 'Current position';
  String get pickupLabel => _es ? 'Recogida' : 'Pickup';
  String get dropOffLabel => _es ? 'Destino' : 'Drop-off';
  String get passengerInstructionsLabel =>
      _es ? 'Instrucciones del pasajero' : 'Passenger instructions';
  // dropoffLabel (camelCase variant) is at line ~2097
  String get reject => _es ? 'Rechazar' : 'Reject';
  String get acceptRide => _es ? 'Aceptar viaje' : 'Accept Ride';
  String pickingUp(String name) =>
      _es ? 'Recogiendo a $name' : 'Picking up $name';
  String droppingOff(String name) =>
      _es ? 'Dejando a $name' : 'Dropping off $name';
  String get arrivedAtPickup =>
      _es ? 'LLEGUÉ AL PUNTO DE RECOGIDA' : 'ARRIVED AT PICKUP';
  String get arrived => _es ? 'Llegué' : 'Arrived';
  String get waitingForRider =>
      _es ? 'ESPERANDO AL PASAJERO' : 'WAITING FOR RIDER';
  String get startTrip => _es ? 'INICIAR VIAJE' : 'START TRIP';
  String get tripInProgress => _es ? 'VIAJE EN CURSO' : 'TRIP IN PROGRESS';
  String get finishTrip => _es ? 'FINALIZAR VIAJE' : 'FINISH TRIP';
  String get startNavigation => _es ? 'Iniciar navegación' : 'Start Navigation';
  String get headToPickup => _es ? 'Hacia pickup' : 'To pickup';
  String get headToDropOff =>
      _es ? 'Dirígete al punto de entrega' : 'Head to drop-off';
  String get headToDestination => _es ? 'Hacia destino' : 'To destination';
  String get tripNoLongerAvailable =>
      _es ? 'Viaje ya no disponible' : 'Trip no longer available';
  String get acceptFailedTryAgain => _es
      ? 'No se pudo aceptar — inténtalo de nuevo'
      : 'Could not accept — try again';
  String availableTrips(int n) => _es
      ? (n == 1 ? '1 viaje disponible' : '$n viajes disponibles')
      : (n == 1 ? '1 trip available' : '$n trips available');
  String get grabTrip => _es ? 'Aceptar viaje' : 'Accept trip';
  String get tripsNearYou => _es ? 'cerca de ti' : 'near you';

  /// Second line of the map callout on an unclaimed trip's pickup
  /// (owner spec 2026-11-01, Lyft's "9 min away").
  String tripCalloutMinAway(int m) => _es ? 'a $m min' : '$m min away';

  /// Second line of the airport map callout: how many other drivers are
  /// near it, as the owner's bucket ("1-5", "30+"…) — "1-5 Drivers" /
  /// "1-5 conductores".
  String airportDriversLabel(String range) =>
      _es ? '$range conductores' : '$range Drivers';

  // ── Trip Complete / Nav UI ─────────────────────────────────────────────────
  String get tripComplete => _es ? 'Viaje completo' : 'Trip Complete';
  String get fareEarned => _es ? 'Tarifa ganada' : 'Fare earned';
  String get rateRider => _es ? 'Calificar pasajero' : 'Rate rider';
  String get totalLabel => _es ? 'Total' : 'Total';
  String get continueDriving =>
      _es ? 'Continuar conduciendo' : 'Continue Driving';
  String get cancelTrip => _es ? 'Cancelar viaje' : 'Cancel Trip';
  String get thenLabel => _es ? 'LUEGO' : 'THEN';
  String toLabel(String dest) => _es ? 'A $dest' : 'TO $dest';
  String get messagesLabel => _es ? 'Mensajes' : 'Messages';
  String get promotionsLabel => _es ? 'Promociones' : 'Promotions';
  String get analyticsLabel => _es ? 'Analíticas' : 'Analytics';
  String get lastTripLabel => _es ? 'Último viaje' : 'Last Trip';

  // ── Driver Promos Screen ─────────────────────────────────────────────────
  String get activePromotions =>
      _es ? 'PROMOCIONES ACTIVAS' : 'ACTIVE PROMOTIONS';
  String get upcomingPromotions =>
      _es ? 'PRÓXIMAS PROMOCIONES' : 'UPCOMING PROMOTIONS';
  String get surgeZoneTitle =>
      _es ? 'Zona de alta demanda' : 'Surge Zone Active';
  String get surgeZoneDesc => _es
      ? 'Gana más en zonas de alta demanda'
      : 'Earn more in high-demand areas';
  String get consecutiveBonus =>
      _es ? 'Bono por viajes consecutivos' : 'Consecutive Trip Bonus';
  String get consecutiveBonusDesc =>
      _es ? 'Completa 3 viajes seguidos' : 'Complete 3 trips in a row';
  String get nightOwlBonus => _es ? 'Bono nocturno' : 'Night Owl Bonus';
  String get nightOwlBonusDesc =>
      _es ? 'Conduce entre 10pm - 4am' : 'Drive between 10pm - 4am';
  String get weekendWarrior =>
      _es ? 'Guerrero de fin de semana' : 'Weekend Warrior';
  String get weekendWarriorDesc =>
      _es ? 'Completa 20 viajes Sáb-Dom' : 'Complete 20 trips Sat-Sun';
  String get airportBonus =>
      _es ? 'Bono de aeropuerto' : 'Airport Pickup Bonus';
  String get airportBonusDesc =>
      _es ? 'Recogidas en el aeropuerto' : 'Pickups at the airport';

  // ── Driver Analytics Screen ──────────────────────────────────────────────
  String get weeklyChart => _es ? 'GRÁFICO SEMANAL' : 'WEEKLY CHART';
  String get activityStats =>
      _es ? 'ESTADÍSTICAS DE ACTIVIDAD' : 'ACTIVITY STATS';
  String get tripsThisWeek => _es ? 'Viajes esta semana' : 'Trips this week';
  String get onlineHoursToday =>
      _es ? 'Horas en línea hoy' : 'Online hours today';
  String get onlineHoursWeek =>
      _es ? 'Horas en línea esta semana' : 'Online hours this week';
  String get avgPerTrip => _es ? 'Promedio por viaje' : 'Avg. per trip';

  // ── Driver Offers Screen ───────────────────────────────────────────────────
  String get goOfflineBtn => _es ? 'Desconectarse' : 'Go Offline';
  String get onlineStatus => _es ? 'EN LÍNEA' : 'ONLINE';
  String get acceptingRide => _es ? 'Aceptando viaje...' : 'Accepting ride...';
  String get findingRidesNearYou =>
      _es ? 'Buscando viajes cerca de ti...' : 'Finding rides near you...';
  String get lookingForRides =>
      _es ? 'Buscando viajes...' : 'Looking for rides...';
  String get newOffersWillAppear => _es
      ? 'Los nuevos viajes aparecerán aquí automáticamente'
      : 'New offers will appear here automatically';
  String get availableRides => _es ? 'Viajes disponibles' : 'Available Rides';
  String get skipOffer => _es ? 'SALTAR' : 'SKIP';
  String get acceptOffer => _es ? 'ACEPTAR' : 'ACCEPT';

  // ── Ride Request Screen ────────────────────────────────────────────────────
  String get tripCancelled => _es ? 'Viaje cancelado' : 'Trip cancelled';
  String get noDriversAvailableTitle =>
      _es ? 'Sin conductores disponibles' : 'No drivers available';
  String get noDriversAvailableMsg => _es
      ? 'No hay conductores disponibles cerca de tu zona en este momento. Te avisaremos en cuanto haya conductores activos cerca de ti.'
      : 'There are no drivers available near your area right now. We will let you know as soon as drivers are active near you.';
  String get scheduleForLater =>
      _es ? 'Agendar para más tarde' : 'Schedule for later';
  String get okBtn => _es ? 'Aceptar' : 'OK';
  String get fastRideLabel => _es ? 'Prioritario' : 'Priority';
  String requestRideWithPrice(String price) =>
      _es ? 'Solicitar viaje · \$$price' : 'Request Ride · \$$price';
  String get requestRide => _es ? 'Solicitar viaje' : 'Request Ride';
  String get premiumTier => 'PREMIUM';
  String get economyTier => 'COMFORT';
  String get comfortTier => 'COMFORT';
  String get paymentLabel => _es ? 'Pago' : 'Payment';
  String get tapToChange => _es ? 'Toca para cambiar' : 'Tap to change';
  String get notAddedTapToSetUp =>
      _es ? 'No agregado — toca para configurar' : 'Not added — tap to set up';
  String payPrice(String price) => _es ? 'Pagar $price' : 'Pay $price';
  String get addPaymentMethodMsg => _es
      ? 'Por favor agrega un método de pago antes de solicitar un viaje.'
      : 'Please add a payment method before requesting a ride.';
  String get cardNotValidMsg => _es
      ? 'Tu tarjeta guardada no pudo ser verificada. Por favor actualiza tu tarjeta e intenta de nuevo.'
      : 'Your saved card could not be verified. Please update your card and try again.';
  String get paymentDeclinedMsg => _es
      ? 'Tu método de pago fue rechazado. Por favor intenta con un método diferente o actualiza los datos de tu tarjeta.'
      : 'Your payment method was declined. Please try a different payment method or update your card details.';
  String get rideScheduledSuccess =>
      _es ? '¡Viaje programado exitosamente!' : 'Ride scheduled successfully!';
  String get paymentMethodLabel => _es ? 'Método de pago' : 'Payment method';
  String get notAdded => _es ? 'No agregado' : 'Not added';
  String get added => _es ? 'Agregado' : 'Added';
  String get addBtn => _es ? 'Agregar' : 'Add';
  String get managePaymentAccounts =>
      _es ? 'Administrar cuentas de pago' : 'Manage payment accounts';
  String get creditOrDebitCard =>
      _es ? 'Tarjeta de crédito o débito' : 'Credit or debit card';

  // ── Payment Retry System ────────────────────────────────────────────────────
  String get cardDeclined => _es ? 'Tarjeta rechazada' : 'Card declined';
  String get cardDeclinedMsg => _es
      ? 'Tu tarjeta fue rechazada por el banco. Intenta con otro método de pago.'
      : 'Your card was declined by the bank. Try a different payment method.';
  String get insufficientFunds =>
      _es ? 'Fondos insuficientes' : 'Insufficient funds';
  String get insufficientFundsMsg => _es
      ? 'No hay fondos suficientes en esta tarjeta. Intenta con otro método de pago.'
      : 'There are not enough funds on this card. Try a different payment method.';
  String get cardExpired => _es ? 'Tarjeta vencida' : 'Card expired';
  String get cardExpiredMsg => _es
      ? 'Tu tarjeta ha vencido. Por favor actualiza los datos de tu tarjeta.'
      : 'Your card has expired. Please update your card details.';
  String get invalidCardNumber => _es ? 'Número inválido' : 'Invalid number';
  String get invalidCardNumberMsg => _es
      ? 'El número de tarjeta es incorrecto. Por favor verifica los datos.'
      : 'The card number is incorrect. Please verify the details.';
  String get paypalDeclined => _es ? 'PayPal rechazado' : 'PayPal declined';
  String get paypalDeclinedMsg => _es
      ? 'PayPal no pudo procesar el pago. Intenta con otro método.'
      : 'PayPal could not process the payment. Try another method.';
  String get networkError => _es ? 'Error de conexión' : 'Network error';
  // A ride list that could not load (no signal, timeout, server restarting)
  // — 2026-10-31: replaces the raw exception text drivers were reading.
  String get loadRidesFailed => _es
      ? 'No pudimos cargar los viajes. Revisa tu señal e intenta de nuevo.'
      : "We couldn't load the rides. Check your signal and try again.";
  String get networkErrorMsg => _es
      ? 'Hubo un problema de conexión. Verifica tu internet e intenta de nuevo.'
      : 'There was a connection problem. Check your internet and try again.';
  String get tryDifferentPaymentMethod =>
      _es ? 'Usar otro método de pago' : 'Try different payment method';
  String get retryConnection =>
      _es ? 'Reintentar conexión' : 'Retry connection';
  String retryWithSameMethod(String method) =>
      _es ? 'Reintentar con $method' : 'Retry with $method';
  String get addNewCard => _es ? 'Agregar nueva tarjeta' : 'Add new card';
  String get genericPaymentError => _es
      ? 'Hubo un problema con el pago. Intenta de nuevo o usa otro método.'
      : 'There was a problem with the payment. Try again or use another method.';
  String get fareEstimateError =>
      _es ? 'Tarifa no disponible' : 'Fare unavailable';
  String get fareEstimateErrorMsg => _es
      ? 'No pudimos calcular una tarifa válida para esta ruta. Ajusta el origen o el destino e inténtalo de nuevo.'
      : "We couldn't calculate a valid fare for this route. Adjust the pickup or destination and try again.";

  String get cancelRideMsg => _es
      ? '¿Estás seguro de que quieres cancelar tu solicitud de viaje?'
      : 'Are you sure you want to cancel your ride request?';
  String get keepWaiting => _es ? 'Seguir esperando' : 'Keep Waiting';
  String get yesCancelBtn => _es ? 'Sí, cancelar' : 'Yes, Cancel';
  String get destination => _es ? 'Destino' : 'Destination';

  // ── Promo Code Screen ──────────────────────────────────────────────────────

  // ── Payment Method Screen ─────────────────────────────────────────────────
  String get setupGooglePayFirst => _es
      ? 'Configura Google Pay en Google Wallet primero.'
      : 'Set up Google Pay in Google Wallet first.';

  // ── Payment Accounts Screen ────────────────────────────────────────────────
  String get paymentAccounts => _es ? 'Cuentas de pago' : 'Payment accounts';
  String get linkAccountsMsg => _es
      ? 'Vincula tus cuentas para pagar más rápido.'
      : 'Link your accounts so you can pay faster.';

  // ── Credit Card Screen ─────────────────────────────────────────────────────
  String get addYourCard => _es ? 'Agrega tu tarjeta' : 'Add your card';
  String get enterCardDetails => _es
      ? 'Ingresa los datos de tu tarjeta de crédito o débito.'
      : 'Enter your credit or debit card details.';
  String get nameOnCard => _es ? 'Nombre en la tarjeta' : 'Name on card';
  String get zipPostalCode => _es ? 'Código postal' : 'ZIP / Postal code';
  String get aptSuiteOptionalLabel =>
      _es ? 'Apt, suite, unidad (opcional)' : 'Apt, suite, unit (optional)';
  String get addressLabel => _es ? 'Dirección' : 'Address';
  String get cityLabel => _es ? 'Ciudad' : 'City';
  String get dayLabel => _es ? 'Día' : 'Day';
  String get agreeToStripeAgreement => _es
      ? 'Acepto el Acuerdo de Cuenta Conectada de Stripe'
      : "I agree to Stripe's Connected Account Agreement";
  String get securedByStripe => _es
      ? 'Tu información está encriptada y segura — nunca la compartimos.'
      : 'Your information is encrypted and secure — never shared.';
  // Card scan screen (Lyft-style scan-first add card, 2026-08-24)
  String get scanCardTitle => _es ? 'Escanear tarjeta' : 'Scan Card';
  String get holdCardToScan => _es
      ? 'Sostén tu tarjeta dentro del marco para escanearla'
      : 'Hold your card to scan';
  // Lyft-layout copy under the camera frame (2026-08-25).
  String get scanYourCardHeading =>
      _es ? 'Escanea tu tarjeta' : 'Scan your card';
  String get scanCardNumberVisible => _es
      ? 'Asegúrate de que el número de la tarjeta sea visible.'
      : 'Make sure your account number is visible.';
  String get scanCardSafestWay => _es
      ? 'Esta es la forma más segura de verificar la información de tu tarjeta, pero puedes escribir los datos manualmente en cualquier momento.'
      : 'This is the safest way to verify your card information, but you can still type card info manually at any time.';
  String get paymentInfoStoredSecurely => _es
      ? 'Tu información de pago se guardará de forma segura.'
      : 'Your payment info will be stored securely.';
  String get typeDetailsInstead =>
      _es ? 'Escribir datos manualmente' : 'Type details instead';
  String get cameraPermissionRequiredForCard => _es
      ? 'Se requiere permiso de cámara para escanear tu tarjeta'
      : 'Camera permission is required to scan your card';
  String get billingAddressHint =>
      _es ? 'Dirección de facturación' : 'Billing address';
  String get aptSuiteOptional =>
      _es ? 'Apto / Suite (opcional)' : 'Apt / Suite (optional)';
  String get cityHint => _es ? 'Ciudad' : 'City';
  String get stateHint => _es ? 'Estado' : 'State';
  String get somethingWentWrong => _es
      ? 'Algo salió mal. Por favor intenta de nuevo.'
      : 'Something went wrong. Please try again.';

  // ── PayPal Checkout Screen ─────────────────────────────────────────────────
  String get couldNotConnectPaypal =>
      _es ? 'No se pudo conectar con PayPal.' : 'Could not connect to PayPal.';
  String get checkPaypalCredentials => _es
      ? 'Asegúrate de que tus credenciales de PayPal estén configuradas en env.dart.'
      : 'Make sure your PayPal credentials are set in env.dart.';

  // ── Schedule Booking Screen ────────────────────────────────────────────────
  String get airportRide => _es ? 'Viaje al aeropuerto' : 'Airport ride';
  String get enterAddressesToSeeRoute => _es
      ? 'Ingresa las direcciones para ver la ruta'
      : 'Enter addresses to see route';
  String get bookScheduledRide => _es ? 'Reservar ahora' : 'Reserve Now';
  String get enterBothAddresses => _es
      ? 'Ingresa el punto de recogida y destino'
      : 'Enter both pickup and destination';
  String get rideScheduled => _es ? 'Viaje programado' : 'Ride scheduled';
  String get readyLabel => _es ? 'Listo' : 'Ready';
  String get bestLabel => _es ? 'MEJOR' : 'BEST';

  // ── Airport Terminal Sheet ─────────────────────────────────────────────────
  String get selectZone => _es ? 'Selecciona zona' : 'Select Zone';
  String get flightNumber => _es ? 'Número de vuelo' : 'Flight number';
  String get confirmLabel => _es ? 'Confirmar' : 'Confirm';

  // ── Face Liveness Screen ───────────────────────────────────────────────────
  String get faceVerification =>
      _es ? 'Verificación facial' : 'Face Verification';
  String get initializingCamera =>
      _es ? 'Inicializando cámara...' : 'Initializing camera...';
  String get lookStraight =>
      _es ? 'Mira directamente a la cámara' : 'Look straight at the camera';
  String get centerFaceInOval =>
      _es ? 'Centra tu rostro en el óvalo' : 'Center your face in the oval';
  String get blinkBothEyes => _es ? 'Parpadea ambos ojos' : 'Blink both eyes';
  String get smileForPhoto =>
      _es ? 'Sonríe para la foto' : 'Smile for the photo';
  String get livenessVerified =>
      _es ? '¡Verificación completada!' : 'Liveness Verified!';
  String get capturingPhoto =>
      _es ? 'Capturando tu foto...' : 'Capturing your photo...';
  String get recordingVerification =>
      _es ? 'Grabando verificación...' : 'Recording verification...';

  // ── Payment Method Screen (extra) ──────────────────────────────────────────
  String get confirmApplePay =>
      _es ? 'Confirmar Apple Pay' : 'Confirm Apple Pay';
  String get applePayPrompt => _es
      ? 'Toca el botón de abajo para confirmar Apple Pay para los viajes de Cruise.'
      : 'Tap the button below to confirm Apple Pay for Cruise rides.';
  String googlePayError(String error) =>
      _es ? 'Error de Google Pay: $error' : 'Google Pay error: $error';
  String applePayError(String error) =>
      _es ? 'Error de Apple Pay: $error' : 'Apple Pay error: $error';
  String get cruiseAccountVerificationDesc => _es
      ? 'Verificación de cuenta Cruise (\$1.00 reembolsable)'
      : 'Cruise account verification (\$1.00 refundable)';

  // ── Payment Accounts Screen (extra) ────────────────────────────────────────
  String get setupApplePayInSettings => _es
      ? 'Configura Apple Pay en Wallet y Apple Pay en Configuración.'
      : 'Set up Apple Pay in Wallet & Apple Pay in Settings.';
  String get googlePaySetUpInWallet => _es
      ? 'Google Pay (configurar en Wallet)'
      : 'Google Pay (set up in Wallet)';
  String get applePaySetUpInWallet =>
      _es ? 'Apple Pay (configurar en Wallet)' : 'Apple Pay (set up in Wallet)';
  String get paymentSecurityNote => _es
      ? 'Tu información de pago está cifrada y almacenada de forma segura. Cruise nunca ve los detalles de tu tarjeta.'
      : 'Your payment information is securely encrypted and stored. Cruise never sees your card details.';
  String get confirmGooglePayVerifyMsg => _es
      ? 'Toca el botón de abajo para verificar que tu cuenta de Google Pay esté lista para los viajes de Cruise.'
      : 'Tap the button below to verify your Google Pay account is ready for Cruise rides.';
  String get confirmApplePayVerifyMsg => _es
      ? 'Toca el botón de abajo para verificar que tu cuenta de Apple Pay esté lista para los viajes de Cruise.'
      : 'Tap the button below to verify your Apple Pay account is ready for Cruise rides.';

  // ── Schedule Booking Screen (extra) ────────────────────────────────────────
  String get tapToSetUp => _es ? 'Toca para configurar' : 'Tap to set up';
  String get creditCardLabel2 => _es ? 'Tarjeta de crédito' : 'Credit card';
  String scheduledForDate(String dateTime) =>
      _es ? '¡Programado para $dateTime!' : 'Scheduled for $dateTime!';
  String rideScheduledMsg(String dateTime) => _es
      ? 'Tu viaje el $dateTime ha sido confirmado.'
      : 'Your ride on $dateTime has been confirmed.';
  String failedToBook(String error) =>
      _es ? 'Error al reservar: $error' : 'Failed to book: $error';
  String airportCodeTapToRemove(String code) =>
      _es ? '$code — toca para quitar' : '$code — tap to remove';

  // ── Airport Terminal Sheet (extra) ─────────────────────────────────────────
  String get flightNumberOptional =>
      _es ? 'Número de Vuelo (opcional)' : 'Flight Number (optional)';
  String get flightNumberHint => _es ? 'ej. AA 1234' : 'e.g. AA 1234';
  String get flightTrackingNote => _es
      ? 'Tu conductor rastreará tu vuelo y ajustará la hora de recogida si hay retraso.'
      : 'Your driver will track your flight and adjust pickup time if delayed.';
  String get confirmAirportDetails =>
      _es ? 'Confirmar Detalles del Aeropuerto' : 'Confirm Airport Details';
  String get airportSurchargeLabel =>
      _es ? 'Recargo de aeropuerto' : 'Airport Surcharge';

  // ── Face Liveness Screen (extra) ───────────────────────────────────────────
  String get slowlyTurnHead => _es
      ? 'Gira lentamente la cabeza hacia un lado'
      : 'Slowly turn your head to the side';
  String get turnLeftOrRight => _es
      ? 'Gira a la izquierda o derecha, luego regresa'
      : 'Turn left or right, then back';
  String get closeAndReopenEyes =>
      _es ? 'Cierra y vuelve a abrir los ojos' : 'Close and reopen your eyes';
  String get giveUsBestSmile =>
      _es ? '¡Danos tu mejor sonrisa!' : 'Give us your best smile!';

  // ── About Screen ──────────────────────────────────────────────────────────
  String get aboutTitle => _es ? 'Acerca de' : 'About';

  // ── Driver Profile Screen ──────────────────────────────────────────────────
  String get profileTitle => _es ? 'Perfil' : 'Profile';
  String get deliveries => _es ? 'Entregas' : 'Deliveries';
  String get lifetimeHighlights =>
      _es ? 'Logros de por vida' : 'Lifetime highlights';

  // ── Cruise Level Screen ────────────────────────────────────────────────────
  String get cruiseLevel => _es ? 'Nivel Cruise' : 'Cruise Level';
  String get earnPointsUnlockRewards => _es
      ? 'Gana puntos y desbloquea recompensas'
      : 'Earn points and unlock rewards';
  String get currentLevel => _es ? 'Nivel actual' : 'Current level';
  String get allLevels => _es ? 'Todos los niveles' : 'All levels';

  // ── Promo (extra) ─────────────────────────────────────────────────────────
  String dollarOff(String amount) => '\$$amount OFF';
  String percentOff(int percent) => '$percent% OFF';
  // Lyft-style promo wording (owner 2026-11-09): no "OFF" badges — the
  // price is already discounted and the payment row says it.
  String get promoApplied => _es ? 'Promo aplicada' : 'Promo applied';
  String get promoThisRide => _es ? ' · a este viaje' : ' · this ride';
  String amountOffTitle(String amount) =>
      _es ? '\$$amount de descuento' : '\$$amount off';
  String percentOffTitle(int percent) =>
      _es ? '$percent% de descuento' : '$percent% off';
  /// The tag beside a discounted price's struck fare (owner 2026-11-09:
  /// "en el precio coloca la etiqueta de $10 off applied").
  String amountOffApplied(String amount) =>
      _es ? '\$$amount off aplicado' : '\$$amount off applied';
  String percentOffApplied(int percent) =>
      _es ? '$percent% off aplicado' : '$percent% off applied';
  String get paymentMethodsHeader =>
      _es ? 'Métodos de pago' : 'Payment methods';
  String get addPaymentMethodRow =>
      _es ? 'Agregar método de pago' : 'Add payment method';
  String get balanceHeader => _es ? 'Saldo' : 'Balance';
  String cashAvailable(String amount) =>
      _es ? '\$$amount disponible' : '\$$amount available';
  String get promoAppliesWhenYouRide =>
      _es ? 'Se aplica solo cuando pides' : 'Applies automatically when you ride';
  String get promoReadyNextRide =>
      _es ? 'Lista para tu próximo viaje' : 'Ready for your next ride';
  String get promoAppliesShort =>
      _es ? 'se aplica solo' : 'applied automatically';
  String get usedPromosHeader => _es ? 'Usadas' : 'Past promos';

  // ── Credit Card (extra) ────────────────────────────────────────────────────
  String get cardCouldNotBeProcessed => _es
      ? 'La tarjeta no pudo ser procesada.'
      : 'Card could not be processed.';

  // ── PayPal (extra) ─────────────────────────────────────────────────────────
  String get paypal => 'PayPal';

  // ── Payment Method / Accounts (extra) ──────────────────────────────────────
  String get cruiseCash => 'Cruise Cash';
  String cardAddedMsg(String card) => _es ? '$card agregada' : '$card added';
  String get arrivalsRidesharePickup =>
      _es ? 'Llegadas - Recogida Rideshare' : 'Arrivals - Rideshare Pickup';

  // ── Driver Profile Screen (extra) ──────────────────────────────────────────
  String get journeyWithCruise =>
      _es ? 'Trayectoria con Cruise' : 'Journey with Cruise';
  String get badges => _es ? 'Insignias' : 'Badges';
  String get viewPublicProfile =>
      _es ? 'Ver perfil público' : 'View public profile';
  String get yourMode => _es ? 'Tu modo' : 'Your mode';
  String get advantageMode => _es ? 'Modo ventaja' : 'Advantage mode';
  String get cruiseProLabel => 'Cruise Pro';
  String get badgeFirstTrip => _es ? 'Primer viaje' : 'First Trip';
  String get badge50Trips => _es ? '50 Viajes' : '50 Trips';
  String get badge100Club => _es ? 'Club 100' : '100 Club';
  String get badge500Elite => _es ? '500 Élite' : '500 Elite';
  String get badgeAnniversary => _es ? 'Aniversario' : 'Anniversary';
  String get completeTripsToEarnBadges => _es
      ? '¡Completa viajes para ganar insignias!'
      : 'Complete trips to earn badges!';
  String get closeLabel => _es ? 'Cerrar' : 'Close';
  String get customerLabel => _es ? 'Cliente' : 'Customer';
  String get negativeLabel => _es ? 'Negativo' : 'Negative';
  String lastAcceptedTrips(int canceled, int total) => _es
      ? '$canceled/$total últimos viajes aceptados'
      : '$canceled/$total last accepted trips';
  String get tripsAccepted => _es ? 'Viajes aceptados' : 'Trips accepted';
  String get completedTrips => _es ? 'Viajes completados' : 'Completed trips';
  String get canceledTrips => _es ? 'Viajes cancelados' : 'Canceled trips';
  String get howCancellationCalculated => _es
      ? 'Cómo se calcula la tasa de cancelación'
      : 'How cancellation rate is calculated';
  String get whyCancellationMatters => _es
      ? 'Por qué importa la tasa de cancelación'
      : 'Why cancellation rate matters';
  String lastExclusiveRequests(int accepted, int total) => _es
      ? '$accepted/$total últimas solicitudes exclusivas'
      : '$accepted/$total last exclusive requests';
  String get exclusiveTripRequests =>
      _es ? 'Solicitudes de viaje exclusivas' : 'Exclusive trip requests';
  String get acceptedLabel => _es ? 'Aceptadas' : 'Accepted';
  String get declinedLabel => _es ? 'Rechazadas' : 'Declined';
  String get howAcceptanceCalculated => _es
      ? 'Cómo se calcula la tasa de aceptación'
      : 'How acceptance rate is calculated';
  String get whyAcceptanceMatters => _es
      ? 'Por qué importa la tasa de aceptación'
      : 'Why acceptance rate matters';
  String get onTimeLabel => _es ? 'A tiempo' : 'On time';
  String get lateLabel => _es ? 'Tarde' : 'Late';
  String get basedOnLastRatings => _es
      ? 'Basado en tus últimas calificaciones de clientes'
      : 'Based on your last ratings from customers';
  String basedOnLastRequests(int n) => _es
      ? 'Basado en tus últimas $n solicitudes aceptadas'
      : 'Based on your last $n accepted requests';
  String get feedbackFromCustomers =>
      _es ? 'Comentarios de clientes' : 'Feedback from customers';
  String get feedbackProfessional =>
      _es ? 'Servicio profesional' : 'Professional service';
  String get feedbackCleanVehicle => _es ? 'Vehículo limpio' : 'Clean vehicle';
  String get feedbackGreatNavigation =>
      _es ? 'Gran navegación' : 'Great navigation';
  String get feedbackFriendlyDriver =>
      _es ? 'Conductor amigable' : 'Friendly driver';
  String get howCancellationCalculatedBody => _es
      ? 'Tu tasa de cancelación se calcula dividiendo los viajes que cancelaste entre el total de viajes aceptados en tus últimas solicitudes.'
      : 'Your cancellation rate is calculated by dividing the trips you canceled by the total accepted trips in your recent requests.';
  String get whyCancellationMattersBody => _es
      ? 'Una tasa de cancelación baja muestra a los pasajeros y a Cruise que eres un conductor confiable. Cancelaciones frecuentes pueden afectar tu acceso a viajes exclusivos.'
      : 'A low cancellation rate shows riders and Cruise that you are a reliable driver. Frequent cancellations may affect your access to exclusive trips.';
  String get howAcceptanceCalculatedBody => _es
      ? 'Tu tasa de aceptación se calcula dividiendo las solicitudes exclusivas que aceptaste entre el total de solicitudes exclusivas recibidas.'
      : 'Your acceptance rate is calculated by dividing the exclusive requests you accepted by the total exclusive requests received.';
  String get whyAcceptanceMattersBody => _es
      ? 'Una alta tasa de aceptación te da prioridad en viajes exclusivos y demuestra compromiso con la plataforma.'
      : 'A high acceptance rate gives you priority for exclusive trips and shows commitment to the platform.';

  // ── Cruise Level Screen (extra) ────────────────────────────────────────────
  String pointsCount(int points) => _es ? '$points puntos' : '$points points';
  String pointsToNextLevel(int points, String level) =>
      _es ? '$points puntos para $level' : '$points points to $level';
  String requirementsForLevel(String level) =>
      _es ? 'Requisitos para $level' : 'Requirements for $level';
  String get currentLabel => _es ? 'Actual' : 'Current';
  String pointsAndRewards(int points, int rewards) => _es
      ? '$points puntos · $rewards recompensas'
      : '$points points · $rewards rewards';
  String get yourCurrentLevel => _es ? 'Tu nivel actual' : 'Your current level';
  String get requirements => _es ? 'Requisitos' : 'Requirements';
  String get rewards => _es ? 'Recompensas' : 'Rewards';
  String get keepGoing => _es ? '¡Sigue adelante!' : 'Keep going!';
  String get viewRewards => _es ? 'Ver recompensas' : 'View rewards';
  String reqAcceptance(int min) =>
      _es ? 'Aceptación ≥ $min%' : 'Acceptance ≥ $min%';
  String reqCancellation(int max) =>
      _es ? 'Cancelación ≤ $max%' : 'Cancellation ≤ $max%';
  String reqSatisfaction(int min) =>
      _es ? 'Satisfacción ≥ $min%' : 'Satisfaction ≥ $min%';
  String reqOnTime(int min) => _es ? 'Puntualidad ≥ $min%' : 'On-time ≥ $min%';
  String get rewardBasicSupport =>
      _es ? 'Soporte básico para conductores' : 'Basic driver support';
  String get rewardStandardAccess =>
      _es ? 'Acceso estándar a viajes' : 'Standard trip access';
  String get rewardFuelTips =>
      _es ? 'Consejos de ahorro de combustible' : 'Fuel savings tips';
  String get rewardPriorityAccess =>
      _es ? 'Acceso prioritario a viajes' : 'Priority trip access';
  String get rewardCashback3 =>
      _es ? '3% de reembolso en gasolina' : '3% cash-back on gas';
  String get rewardPremiumSupport =>
      _es ? 'Soporte premium 24/7' : '24/7 premium support';
  String get rewardTuitionDiscount => _es
      ? 'Descuento en matrícula universitaria'
      : 'University tuition discount';
  String get rewardAllGold =>
      _es ? 'Todas las recompensas Gold' : 'All Gold rewards';
  String get rewardCashback6 =>
      _es ? '6% de reembolso en gasolina' : '6% cash-back on gas';
  String get rewardMaintenanceDiscount => _es
      ? 'Descuentos en mantenimiento vehicular'
      : 'Vehicle maintenance discounts';
  String get rewardAirportQueue =>
      _es ? 'Cola prioritaria en aeropuerto' : 'Priority airport queue';
  String get rewardExclusivePromos =>
      _es ? 'Promociones exclusivas' : 'Exclusive promotions';
  String get rewardAllPlatinum =>
      _es ? 'Todas las recompensas Platinum' : 'All Platinum rewards';
  String get rewardCashback10 =>
      _es ? '10% de reembolso en gasolina' : '10% cash-back on gas';
  String get rewardFreeInspections =>
      _es ? 'Inspecciones vehiculares gratuitas' : 'Free vehicle inspections';
  String get rewardConcierge =>
      _es ? 'Soporte de conserje dedicado' : 'Dedicated concierge support';
  String get rewardEarningsMultiplier => _es
      ? 'Multiplicador de ganancias más alto'
      : 'Highest earnings multiplier';
  String get rewardDiamondEvents =>
      _es ? 'Eventos exclusivos Diamond' : 'Exclusive Diamond events';

  // ── Map Screen ─────────────────────────────────────────────────────────────
  String get detectingLocation =>
      _es ? 'Detectando tu ubicación...' : 'Detecting your location...';
  String get invalidCoordinatesError => _es
      ? 'La dirección no tiene coordenadas válidas.'
      : 'The address has no valid coordinates.';
  String get routeNotFoundError => _es
      ? 'No se pudo trazar una ruta real. Verifica origen/destino e intenta de nuevo.'
      : 'Could not find a route. Please verify origin/destination and try again.';
  String get selectValidDestination => _es
      ? 'Selecciona un destino válido para continuar.'
      : 'Select a valid destination to continue.';
  String get planYourDestination =>
      _es ? 'Planifica tu destino' : 'Plan your destination';
  String get moveMapChooseDestination => _es
      ? 'Mueve el mapa y elige a dónde ir'
      : 'Move map and choose where to go';
  String get planYourRide => _es ? 'Planifica tu viaje' : 'Plan your ride';
  String get forMe => _es ? 'Para mí' : 'For me';
  String get pickupHint => _es ? 'Recogida' : 'Pickup';
  String get addressResultsError => _es
      ? 'No se pudieron cargar los resultados de dirección.'
      : 'Could not load address results.';
  String get gatheringOptions =>
      _es ? 'Recopilando opciones' : 'Gathering options';
  String discountApplied(int percent) =>
      _es ? '$percent% de descuento aplicado' : '$percent% discount applied';
  String get selectYourRide => _es ? 'Selecciona tu viaje' : 'Select your ride';
  String get fasterTag => _es ? 'Más rápido' : 'Faster';
  String get pickupNow => _es ? 'Recoger ahora' : 'Pickup now';
  String get pickupLater => _es ? 'Recoger después' : 'Pickup later';
  String get whenNeedRide =>
      _es ? '¿Cuándo necesitas un viaje?' : 'When do you need a ride?';
  String get nowSubtitle =>
      _es ? 'Pide un viaje, sube y vámonos' : 'Request a ride, hop in, and go';
  String get laterLabel => _es ? 'Después' : 'Later';
  String get laterSubtitle => _es
      ? 'Reserva para mayor tranquilidad'
      : 'Reserve for extra peace of mind';
  String get nextButton => _es ? 'Siguiente' : 'Next';
  String get pickDate => _es ? 'Elige una fecha' : 'Pick a date';
  String get pickTime => _es ? 'Elige una hora' : 'Pick a time';
  String get confirmButton => _es ? 'Confirmar' : 'Confirm';
  String get confirmPickupSpot =>
      _es ? 'Confirma el punto de recogida' : 'Confirm pickup spot';
  String get moveMapAdjustPickup => _es
      ? 'Mueve el mapa para ajustar tu recogida'
      : 'Move the map to adjust your pickup';
  String scheduledFor(String text) =>
      _es ? 'Programado para $text' : 'Scheduled for $text';
  String get addNoteForDriver =>
      _es ? 'Agregar nota para el conductor' : 'Add note for driver';
  String get selectPayment => _es ? 'Seleccionar pago' : 'Select payment';
  String get noteForDriver =>
      _es ? 'Nota para el conductor' : 'Note for driver';
  String get noteHint => _es
      ? 'ej. Estoy en la entrada principal'
      : "e.g. I'm at the front entrance";
  String get saveButton => _es ? 'Guardar' : 'Save';
  String promoDiscountApplied(int percent) => _es
      ? '$percent% de descuento promocional aplicado'
      : '$percent% promotional discount applied';
  String payAmount(String price) => _es ? 'Pagar $price' : 'Pay $price';
  String bookScheduledRidePrice(String price) =>
      _es ? 'Reservar ahora · $price' : 'Reserve Now · $price';
  String get paymentMethodTitle => _es ? 'Método de pago' : 'Payment method';
  String get addedLabel => _es ? 'Agregado' : 'Added';
  String get addButton => _es ? 'Agregar' : 'Add';
  String get notAddedTapSetup =>
      _es ? 'No agregado — toca para configurar' : 'Not added — tap to set up';
  String get googlePayNotAvailable => _es
      ? 'Google Pay no está disponible en este dispositivo.'
      : 'Google Pay is not available on this device.';
  String get completeSetupQuestion =>
      _es ? '¿Completaste la configuración?' : 'Did you complete setup?';
  String confirmLinkedAccount(String name) => _es
      ? 'Confirma que vinculaste tu cuenta de $name.'
      : 'Confirm that you linked your $name account.';
  String get notYet => _es ? 'Aún no' : 'Not yet';
  String get yesLinked => _es ? 'Sí, está vinculado' : "Yes, it's linked";
  String linkedSuccessfully(String name) =>
      _es ? '$name vinculado exitosamente' : '$name linked successfully';
  String get lookingForDriver =>
      _es ? 'Buscando tu conductor' : 'Looking for your driver';
  String get driverFound => _es ? '¡Conductor encontrado!' : 'Driver found!';
  String get isOnTheWay => _es ? 'está en camino' : 'is on the way';
  String findingBestNearby(String name) => _es
      ? 'Encontrando el mejor $name cercano'
      : 'Finding the best $name nearby';
  String arrivingIn(String name, String eta) =>
      _es ? '$name · llegando en $eta' : '$name · arriving in $eta';
  String get dropoffLabel => _es ? 'Destino' : 'Drop-off';
  String get driverContacted =>
      _es ? 'Conductor contactado.' : 'Driver contacted.';
  String get callDriver => _es ? 'Llamar conductor' : 'Call Driver';
  String get stopSearchingQuestion =>
      _es ? '¿Dejar de buscar?' : 'Stop Searching?';
  String get cancelRideConfirmation => _es
      ? '¿Estás seguro de que quieres cancelar este viaje? Puede aplicar una tarifa de cancelación.'
      : 'Are you sure you want to cancel this ride? A cancellation fee may apply.';
  String get stopSearchingConfirmation => _es
      ? '¿Estás seguro de que quieres dejar de buscar un conductor?'
      : 'Are you sure you want to stop looking for a driver?';
  String get keepRide => _es ? 'Mantener viaje' : 'Keep Ride';
  String get cancelButton => _es ? 'Cancelar' : 'Cancel';
  String get tripCancelledByOperator => _es
      ? 'Tu viaje ha sido cancelado. Por favor solicita un nuevo viaje.'
      : 'Your trip has been cancelled. Please request a new ride.';
  String get okButton => _es ? 'OK' : 'OK';
  // Welcome push — shown once, the moment the account is approved (never
  // on a signup timer, no promo code).
  String get welcomeNotifTitle =>
      _es ? '¡Bienvenido a Cruise! 🎉' : 'Welcome to Cruise! 🎉';
  String get welcomeNotifBody => _es
      ? 'Tu cuenta está aprobada — ya puedes pedir tu primer viaje.'
      : "Your account is approved — you're all set for your first ride.";
  String arrivalTime(String time) => _es ? 'Llegada $time' : 'Arrival $time';
  String etaLabel(String eta) => 'ETA $eta';
  String get addOrChange => _es ? 'Agregar o\nCambiar' : 'Add or\nChange';
  String get howsYourRide =>
      _es ? '¿Cómo va tu viaje?' : "How's your ride going?";
  String get rateOrTip => _es ? 'Calificar o propina' : 'Rate or tip';
  String driverAtPickup(String name) =>
      _es ? '$name está en el punto de recogida' : '$name is at pickup';
  String driverOnTheWay(String name) =>
      _es ? '$name está en camino' : '$name is on the way';
  String get enterAddressesFirst => _es
      ? 'Ingresa las direcciones de recogida y destino primero'
      : 'Enter pickup and destination addresses first';
  String rideScheduledFor(String label) =>
      _es ? '¡Viaje programado para $label!' : 'Ride scheduled for $label!';
  String get rideScheduledTitle => _es ? 'Viaje programado' : 'Ride scheduled';
  String rideScheduledMessage(String label) => _es
      ? 'Tu viaje de $label ha sido confirmado.'
      : 'Your $label ride has been confirmed.';
  String get searchingDriverTitle =>
      _es ? 'Buscando conductor' : 'Searching driver';
  String searchingDriverMessage(String name) => _es
      ? 'Estamos buscando el mejor $name cercano.'
      : 'We are finding the best $name nearby.';
  String get driverAssignedTitle =>
      _es ? 'Conductor asignado' : 'Driver assigned';
  String driverAssignedMessage(String name, String eta) =>
      _es ? '$name está en camino en $eta' : '$name is on the way in $eta';
  String get tripCompletedTitle => _es ? 'Viaje completado' : 'Trip completed';
  String get arrivedAtDestination => _es
      ? 'Has llegado a tu destino.'
      : 'You have arrived at your destination.';
  String get tripStartedTitle => _es ? 'Viaje iniciado' : 'Trip started';
  String headingToDestination(String dest) =>
      _es ? 'Ahora te diriges a $dest' : 'You are now heading to $dest';
  String get driverArrivedTitle => _es ? 'Conductor llegó' : 'Driver arrived';
  String driverArrivedMessage(String name) => _es
      ? '$name ha llegado al punto de recogida.'
      : '$name has arrived at the pickup location.';
  String get loadingAddress =>
      _es ? 'Cargando dirección...' : 'Loading address...';

  // ── Rider Home Screen ──
  String get rideInProgress => _es ? 'Viaje en progreso' : 'Ride in progress';
  String promoLockedProgress(int completed) => _es
      ? '$completed / 3 viajes completados'
      : '$completed / 3 rides completed';
  String get promoWelcomeBody => _es
      ? 'Como bienvenida a Cruise, ¡disfruta un 10% de descuento en tu primer viaje! Esta oferta exclusiva solo puede usarse una vez y se aplicará automáticamente a tu próximo viaje.'
      : 'As a welcome to Cruise, enjoy 10% off your first ride! This exclusive offer can only be used once and will be applied automatically to your next ride.';
  String get searchHomeAddress =>
      _es ? 'Buscar tu dirección de casa' : 'Search your home address';
  String get searchWorkAddress =>
      _es ? 'Buscar tu dirección de trabajo' : 'Search your work address';
  String get savePlace1 => _es ? 'Guardar lugar 1' : 'Save Place 1';
  String get editPlace1 => _es ? 'Editar lugar 1' : 'Edit Place 1';
  String get savePlace2 => _es ? 'Guardar lugar 2' : 'Save Place 2';
  String get editPlace2 => _es ? 'Editar lugar 2' : 'Edit Place 2';
  String get searchAnAddress =>
      _es ? 'Buscar una dirección' : 'Search an address';
  String get notificationsTitle => _es ? 'Notificaciones' : 'Notifications';
  String get driverLabel => _es ? 'Conductor' : 'Driver';
  String get minSuffix => _es ? 'min' : 'min';
  // Fleet descriptions
  String get vipDesc => _es
      ? 'SUV de lujo con comodidades premium'
      : 'Luxury SUV with premium amenities';
  String get suvXlDesc => _es
      ? 'SUV grande para grupos y equipaje'
      : 'Full-size SUV for groups and luggage';
  String get suvXlFeatures => _es
      ? 'Hasta 6 • Equipaje XL • Climatizado'
      : 'Up to 6 • XL luggage • Climate';
  String get vipFeatures => _es
      ? 'Espacioso • Cuero • Snacks y Bebidas'
      : 'Spacious • Leather • Snacks & Drinks';
  String get premiumDesc => _es
      ? 'Sedán elegante para cualquier ocasión'
      : 'Elegant sedan for any occasion';
  String get premiumFeatures =>
      _es ? 'Confort • Clima • Cargador' : 'Comfort • Climate • Charger';
  String get comfortDesc =>
      _es ? 'Viaje confiable al mejor precio' : 'Reliable ride at great value';
  String get comfortFeatures =>
      _es ? 'Limpio • Seguro • Eficiente' : 'Clean • Safe • Efficient';

  // ── Driver Home ──
  String get rider => _es ? 'Pasajero' : 'Rider';
  String get driver => _es ? 'Conductor' : 'Driver';
  String get goodMorning => _es ? 'Buenos días' : 'Good morning';
  String get goodAfternoon => _es ? 'Buenas tardes' : 'Good afternoon';
  String get goodEvening => _es ? 'Buenas noches' : 'Good evening';

  // ── Driver Menu ──
  String get emailUs => _es ? 'Envíanos un correo' : 'Email Us';
  String get available247 => _es ? 'Disponible 24/7' : 'Available 24/7';
  String get faqLabel => _es ? 'Preguntas Frecuentes' : 'FAQ';
  String get commonQuestions => _es ? 'Preguntas comunes' : 'Common questions';
  String get signOutTitle => _es ? 'Cerrar sesión' : 'Sign Out';
  String get signOutConfirmation => _es
      ? '¿Estás seguro de que deseas cerrar sesión?'
      : 'Are you sure you want to sign out?';
  String get signOutButton => _es ? 'Cerrar sesión' : 'Sign Out';
  String get cruiseLevelTiers => _es
      ? 'Plata → Oro → Platino → Élite'
      : 'Silver → Gold → Platinum → Elite';

  // ── Driver Login ──
  String get accountIsRider => _es
      ? 'Esta cuenta está registrada como pasajero. Por favor usa el inicio de sesión de pasajero.'
      : 'This account is registered as a rider. Please use the rider login.';
  String get accountDeleted =>
      _es ? 'Esta cuenta ya no existe' : 'This account no longer exists';
  String get accountDeactivated2 => _es
      ? 'Tu cuenta ha sido desactivada'
      : 'Your account has been deactivated';
  String get driverBadge => _es ? 'Conductor' : 'Driver';
  String get welcomeBackDriver =>
      _es ? 'Bienvenido de nuevo,\nConductor' : 'Welcome back,\nDriver';
  String get signInToEarn => _es
      ? 'Inicia sesión para empezar a ganar con Cruise'
      : 'Sign in to start earning with Cruise';
  String get passwordLabel => _es ? 'Contraseña' : 'Password';
  String get orDivider => _es ? 'O' : 'OR';
  String get signUpToDrive =>
      _es ? 'Regístrate para conducir' : 'Sign up to drive';
  String get lookingToRide => _es ? '¿Buscas un viaje? ' : 'Looking to ride? ';
  String get switchToRider => _es ? 'Cambiar a pasajero' : 'Switch to rider';

  // ── Driver phone onboarding (welcome → OTP → name) ──
  String get welcomeAboard => _es ? 'Bienvenido a bordo' : 'Welcome aboard';
  String get enterNumberToSignUp => _es
      ? 'Ingresa tu número para registrarte o iniciar sesión.'
      : 'Enter your number to sign up or log in.';
  String get usPhoneHint => '(555) 123-4567';
  String get welcomeToCruiseTitle =>
      _es ? 'Bienvenido a Cruise' : 'Welcome to Cruise';
  String get newNumberFindAccount => _es
      ? '¿Nuevo número? Encuentra tu cuenta.'
      : 'New number? Find your account.';
  String get findYourAccountTitle =>
      _es ? 'Encuentra tu cuenta' : 'Find your account';
  String get findYourAccountSubtitle => _es
      ? 'Ingresa el email de tu cuenta y te enviaremos un código para entrar.'
      : "Enter the email on your account and we'll send you a code to sign in.";
  String get noAccountFoundWithEmail => _es
      ? 'No se encontró ninguna cuenta con ese email.'
      : 'No account found with that email.';
  String get updatePhoneInProfile => _es
      ? 'Entraste con email. Actualiza tu número en tu perfil para mantener tu cuenta al día.'
      : "You're in! Update your phone number in your profile to keep your account current.";
  String get tooManyAttempts => _es
      ? 'Demasiados intentos. Espera un momento e inténtalo de nuevo.'
      : 'Too many attempts. Please wait and try again.';
  String get nameAsRidersSeeIt =>
      _es ? 'Así te verán los pasajeros.' : 'This is how riders will see you.';
  String get nameAsDriversSeeIt => _es
      ? 'Así te verán los conductores.'
      : 'This is how drivers will see you.';
  String get emailOptionalLabel =>
      _es ? 'Correo electrónico (opcional)' : 'Email (optional)';
  String get enterValidEmail =>
      _es ? 'Ingresa un correo válido' : 'Enter a valid email';

  // ── Driver Signup ──
  String get photoNotClear => _es ? 'Foto no clara' : 'Photo Not Clear';
  String get imageQualityTooLow => _es
      ? 'La calidad de la imagen es demasiado baja. Por favor toma una foto clara y bien iluminada.'
      : 'Image quality is too low. Please take a clear, well-lit photo.';
  String get useCamera => _es ? 'Usar Cámara' : 'Use Camera';
  String stepOf(int step, int total) =>
      _es ? 'Paso $step de $total' : 'Step $step of $total';
  String photoOf(int photo, int total) =>
      _es ? 'Foto $photo de $total' : 'Photo $photo of $total';
  String get firstNameLabel => _es ? 'Nombre' : 'First name';
  String get lastNameLabel => _es ? 'Apellido' : 'Last name';
  String get emailAddressLabel => _es ? 'Correo electrónico' : 'Email address';
  String get phoneNumberLabel => _es ? 'Número de teléfono' : 'Phone number';
  String get vehicleMake => _es ? 'Marca' : 'Make';
  String get vehicleModel => _es ? 'Modelo' : 'Model';
  String get vehicleYear => _es ? 'Año' : 'Year';
  String get vehicleColor => _es ? 'Color' : 'Color';
  String get vehicleDoors => _es ? 'Puertas' : 'Doors';
  String get vehicleSeatbelts => _es ? 'Cinturones' : 'Seatbelts';
  String get addVehicleTitle =>
      _es ? 'Agregar vehículo personal' : 'Add Personal Vehicle';
  String get useThisVehicle => _es ? 'Usar' : 'Use';
  String get inUse => _es ? 'En uso' : 'In use';
  String get requiresAttention =>
      _es ? 'Requiere atención' : 'Requires attention';
  String get pendingApproval =>
      _es ? 'Pendiente de aprobación' : 'Pending approval';
  String get vehicleNowInUse => _es ? 'Vehículo en uso' : 'Vehicle now in use';
  // Multi-vehicle switch (owner spec 2026-10-29).
  String get useVehicleAction => _es ? 'Usar vehículo' : 'Use vehicle';
  String get selectedVehicle =>
      _es ? 'Vehículo seleccionado' : 'Selected vehicle';
  String get vehicleSwitchBlockedOnTrip => _es
      ? 'Termina el viaje en curso antes de cambiar de vehículo.'
      : 'Finish your current trip before switching vehicles.';
  String get vehicleNotReadyToUse => _es
      ? 'Este vehículo aún no está aprobado para usarse.'
      : 'This vehicle is not approved for use yet.';
  String get vehicleAwaitingApprovalHint => _es
      ? 'Podrás usarlo cuando aprobemos el vehículo y sus documentos.'
      : 'You can use it once we approve the vehicle and its documents.';
  String get docsPendingReviewTitle => _es ? 'En revisión' : 'Under review';
  String get docsPendingReviewSubtitle => _es
      ? 'Estamos revisando los documentos de este vehículo.'
      : "We're reviewing this vehicle's documents.";
  String get licensePlateLabel =>
      _es ? 'Número de placa' : 'License plate number';
  String get vehicleRequirements => _es
      ? 'El vehículo debe ser del 2010 o más nuevo, 4 puertas, y pasar una inspección vehicular.'
      : 'Vehicle must be 2010 or newer, 4-door, and pass a vehicle inspection.';
  String get completeAllItems => _es
      ? 'Complete todos los elementos para continuar'
      : 'Complete all items to continue';
  String get ssnLabel =>
      _es ? 'Número de Seguro Social' : 'Social Security Number';
  String get requiredBadge => _es ? 'Requerido' : 'Required';
  String get ssnEntered => _es ? 'SSN ingresado ✓' : 'SSN entered ✓';
  String get enterSsn => _es
      ? 'Ingresa tu Número de Seguro Social'
      : 'Enter your Social Security Number';
  String get ssnEncryptedNote => _es
      ? 'Tu SSN está encriptado y solo se usa para verificación de identidad.'
      : 'Your SSN is encrypted and only used for identity verification.';
  String get biometricFaceCheck =>
      _es ? 'Verificación Biométrica Facial' : 'Biometric Face Check';
  String get faceLivenessVerified =>
      _es ? 'Verificación facial completada ✓' : 'Face liveness verified ✓';
  String get biometricInstructions => _es
      ? 'Mira, gira, parpadea — toma ~15 segundos'
      : 'Look, turn, blink — takes ~15 seconds';
  String get licenseFrontLabel => _es ? 'Licencia Frente' : 'License Front';
  String get licenseBackLabel => _es ? 'Licencia Reverso' : 'License Back';
  String get ssnShortLabel => _es ? 'SSN' : 'SSN';
  String get faceCheckLabel => _es ? 'Verificación Facial' : 'Face Check';
  String get faceCheckTakeSelfie => _es ? 'Tomar selfie' : 'Take a selfie';
  // The shared capture camera (2026-10-23, owner spec: every camera wears
  // the license-capture design) — doc hint + profile photo title.
  String get captureDocHint => _es
      ? 'Asegúrate de que el documento se vea completo, claro y con buena iluminación'
      : 'Make sure the whole document is clear, well-lit, and easy to read';
  String get captureProfilePhotoTitle =>
      _es ? 'Toma tu foto de perfil' : 'Take your profile photo';
  String get faceCheckFrameHint => _es
      ? 'Asegúrate de que tu rostro se vea claro, centrado y con buena iluminación'
      : 'Make sure your face is clear, centered, and well-lit';
  // GO button face-review states + pushes (2026-10-23, owner spec)
  String get goVerify => _es ? 'Verificar' : 'Verify';
  // Dispatch GO switch (2026-10-23, owner spec — instant per-driver pause).
  String get goOnlineDisabledTitle =>
      _es ? 'No puedes conectarte' : 'You can\'t go online';
  String get goOnlineDisabledBody => _es
      ? 'No puedes conectarte en este momento. Contacta soporte si crees que es un error.'
      : 'You can\'t go online right now. Contact support if you think this is a mistake.';
  String get offerDeclinedBanner => _es
      ? 'Rechazaste una solicitud de viaje'
      : 'You declined a ride request';
  String get goOnlineEnabledBody =>
      _es ? 'Ya puedes conectarte de nuevo' : 'You can go online again';
  String get faceReviewPending =>
      _es ? 'Selfie en revisión' : 'Selfie under review';
  // The daily selfie could not be uploaded (2026-10-29): the GO still goes
  // through (fail-open), but the stamp never landed so it WILL be asked
  // again — say so instead of looking like a bug.
  String get faceCheckUploadFailed => _es
      ? 'No se pudo verificar la selfie, se volverá a pedir'
      : 'The selfie could not be verified, it will be asked again';
  // The camera never handed the shot back (2026-10-31): the shutter used
  // to spin forever — now it resets and says so.
  String get faceCheckShotFailed => _es
      ? 'No se pudo tomar la foto, intenta de nuevo'
      : "The photo couldn't be taken, please try again";
  // The verifying wait inside the selfie screen (2026-10-23, owner spec):
  // after the retaken photo the page does NOT close — it holds this loading
  // until dispatch's decision lands, then closes already-connecting.
  String get faceCheckVerifyingTitle =>
      _es ? 'Verificando tu selfie' : 'Verifying your selfie';
  String get faceCheckVerifyingBody => _es
      ? 'Estamos revisando que cumplas con la vestimenta correcta y profesional. Esto toma unos segundos.'
      : 'We are reviewing that you meet the correct, professional attire rules. This takes a few seconds.';
  String get faceRejectedTitle => _es ? 'Selfie rechazada' : 'Selfie rejected';
  String get faceRejectedBody => _es
      ? 'No cumple con las normas de vestimenta. Tómate otra foto con la vestimenta requerida.'
      : 'Does not meet the dress code rules. Take a new photo with the required attire.';
  String get faceApprovedTitle =>
      _es ? '✅ Selfie aprobada' : '✅ Selfie approved';
  String get faceApprovedBody => _es
      ? 'Ya puedes conectarte y recibir viajes'
      : 'You can go online and receive rides now';
  String get uploadedStatus => _es ? 'Subido ✓' : 'Uploaded ✓';
  String get missingStatus => _es ? 'Faltante' : 'Missing';
  String get providedStatus => _es ? 'Proporcionado ✓' : 'Provided ✓';
  String get notCompletedStatus => _es ? 'No completado' : 'Not completed';
  String get documentsComplete =>
      _es ? 'Documentos completos' : 'Documents complete';
  String get reviewAndSubmit => _es ? 'Revisar y Enviar' : 'Review & Submit';
  String get confirmBeforeSubmit => _es
      ? 'Confirma tus datos antes de enviar'
      : 'Confirm your details before submitting';
  String get nameLabel => _es ? 'Nombre' : 'Name';
  String get emailLabel => _es ? 'Correo' : 'Email';
  String get phoneLabel => _es ? 'Teléfono' : 'Phone';
  String get vehicleLabel => _es ? 'Vehículo' : 'Vehicle';
  String get plateLabel => _es ? 'Placa' : 'Plate';
  String get agreeTermsText => _es
      ? 'Acepto los Términos de Servicio para Conductores de Cruise, reconozco la Política de Privacidad y consiento a una verificación de antecedentes.'
      : "I agree to Cruise's Driver Terms of Service, acknowledge the Privacy Policy, and consent to a background check.";
  String get agreeContractorText => _es
      ? 'Acepto el Acuerdo de Contratista Independiente.'
      : 'I agree to the Independent Contractor Agreement.';
  String get agreementAcceptFailed => _es
      ? 'No se pudo registrar tu aceptación — revisa tu conexión e inténtalo de nuevo.'
      : 'Could not record your acceptance — check your connection and try again.';
  String get readContractorAgreement => _es
      ? 'Leer el Acuerdo de Contratista Independiente'
      : 'Read the Independent Contractor Agreement';
  String get agreeBackgroundCheckText => _es
      ? 'He leído y acepto el documento de Divulgación y Autorización de Verificación de Antecedentes (FCRA).'
      : 'I have read and agree to the Background Check Disclosure and Authorization (FCRA).';
  String get agreePrivacyPolicyText => _es
      ? 'He leído y acepto la Política de Privacidad y las políticas de la app y la compañía.'
      : 'I have read and agree to the Privacy Policy and the app and company policies.';
  String get readDriverTermsDoc =>
      _es ? 'Leer los Términos de Servicio' : 'Read the Terms of Service';
  String get readBackgroundCheckDoc => _es
      ? 'Leer el documento de verificación de antecedentes'
      : 'Read the background check document';
  String get readPrivacyPolicyDoc =>
      _es ? 'Leer la Política de Privacidad' : 'Read the Privacy Policy';
  String get readAllDocsCheckbox => _es
      ? 'He leído los siguientes documentos:'
      : 'I have read the following documents:';
  String get acceptAllDocsCheckbox => _es
      ? 'Acepto y estoy de acuerdo con los siguientes documentos:'
      : 'I accept and agree with the following documents:';
  String get acceptDocsAboveText => _es
      ? 'Acepto y estoy de acuerdo con los documentos anteriores.'
      : 'I accept and agree with the documents above.';
  String get readAcceptAllDocsText => _es
      ? 'He leído, acepto y estoy de acuerdo con los términos, condiciones y políticas.'
      : 'I have read, accept, and agree with the terms, conditions, and policies.';
  String get docLinkDriverTerms =>
      _es ? 'Términos de Servicio para Conductores' : 'Driver Terms of Service';
  String get docLinkBackgroundCheck => _es
      ? 'Divulgación y Autorización de Verificación de Antecedentes'
      : 'Background Check Disclosure & Authorization';
  String get docLinkPrivacyPolicy => _es
      ? 'Política de Privacidad y políticas de la compañía'
      : 'Privacy Policy & company policies';
  String get docLinkContractor => _es
      ? 'Acuerdo de Contratista Independiente'
      : 'Independent Contractor Agreement';
  String get driverTermsOfServiceMenu =>
      _es ? 'Términos de Servicio para Conductores' : 'Driver Terms of Service';
  String get driverTermsOfServiceMenuSubtitle =>
      _es ? 'Lee y acepta los términos' : 'Review and accept the terms';
  String get applicationReviewNote => _es
      ? 'Tu solicitud y verificación de antecedentes serán revisadas en 24-48 horas. Se te notificará por correo una vez aprobado.'
      : 'Your application and background check will be reviewed within 24-48 hours. You will be notified via email once approved.';

  // ── Driver Earnings ──
  String get tripsStatLabel => _es ? 'Viajes' : 'Trips';
  String get onlineStatLabel => _es ? 'En línea' : 'Online';
  String get tipsStatLabel => _es ? 'Propinas' : 'Tips';

  // ── Driver Trip History ──
  String get todayDatePrefix => _es ? 'Hoy' : 'Today';
  String get yesterdayDatePrefix => _es ? 'Ayer' : 'Yesterday';
  String get tripFallback => _es ? 'Viaje' : 'Trip';
  String get cancelledBadge => _es ? 'Cancelado' : 'Cancelled';
  String get tipSuffix => _es ? 'propina' : 'tip';
  String get tripDetails => _es ? 'Detalles del Viaje' : 'Trip Details';
  String get cancelledTrip => _es ? 'Viaje Cancelado' : 'Cancelled Trip';
  String get pickupUpperLabel => _es ? 'RECOGIDA' : 'PICKUP';
  String get dropoffUpperLabel => _es ? 'DESTINO' : 'DROPOFF';
  String get fareLabel => _es ? 'Tarifa' : 'Fare';
  String get distanceLabel => _es ? 'Distancia' : 'Distance';
  String get durationLabel => _es ? 'Duración' : 'Duration';
  String get tipLabel => _es ? 'Propina' : 'Tip';

  // ── Driver Pending Review ──
  String get applicationNotApproved => _es
      ? 'Tu solicitud no fue aprobada en este momento.'
      : 'Your application was not approved at this time.';
  String get applicationSubmittedDone =>
      _es ? 'Solicitud enviada' : 'Application submitted';
  String get allDocsReceivedDone =>
      _es ? 'Todos los documentos recibidos' : 'All documents received';
  String get backgroundCheckDone =>
      _es ? 'Verificación de antecedentes' : 'Background check';
  String get identityVerifiedDone =>
      _es ? 'Identidad verificada ✓' : 'Identity verified ✓';
  String get finalReviewDone => _es ? 'Revisión final' : 'Final review';
  String get approvedByDispatch =>
      _es ? 'Aprobado ✓' : 'Approved ✓';
  String get applicationRejected =>
      _es ? 'Verificación Rechazada' : 'Verification Rejected';
  String get rejectionDescription => _es
      ? 'Tu verificación fue rechazada. Por favor intenta de nuevo y revisa cada requisito cuidadosamente para que coincida con tu información.'
      : 'Your verification was rejected. Please try again and review each requirement carefully so it matches your information.';
  String get backToWelcome => _es ? 'Volver al Inicio' : 'Back to Welcome';

  // ── License Scanner ──
  String get alignLicenseInstruction => _es
      ? 'Alinea tu licencia dentro del marco y presiona el botón para escanear'
      : 'Align your license within the frame and tap the button to scan';
  String get noDocumentDetected => _es
      ? 'No se detectó un documento válido. Intenta de nuevo con mejor iluminación.'
      : 'No valid document detected. Try again with better lighting.';

  // ── Payout Methods ──
  String get plaidLinkDescription => _es
      ? 'Recibe tus pagos semanales directo a tu cuenta. Los pagos se procesan cada martes.'
      : 'Receive your weekly earnings directly to your account. Payments are processed every Tuesday.';
  String get connectingLabel => _es ? 'Conectando...' : 'Connecting...';
  String get connectBankForCashouts => _es
      ? 'Agrega una cuenta bancaria para recibir\ntus ganancias cada semana'
      : 'Add a bank account to receive\nyour weekly earnings';
  String get defaultBadge => _es ? 'Predeterminado' : 'Default';
  String get bankTransferType =>
      _es ? 'Transferencia bancaria' : 'Bank transfer';
  String get checkingAccount => _es ? 'Corriente' : 'Checking';
  String get savingsAccount => _es ? 'Ahorros' : 'Savings';
  String get bankNameLabel => _es ? 'Nombre del banco' : 'Bank name';
  String get routingNumberLabel => _es ? 'Número de ruta' : 'Routing number';
  String get accountNumberLabel => _es ? 'Número de cuenta' : 'Account number';
  String get infoEncryptedSecure => _es
      ? 'Tu información está encriptada y segura'
      : 'Your information is encrypted and secure';
  String get linkAccountButton => _es ? 'Vincular cuenta' : 'Link account';
  String get addDebitCardTitle =>
      _es ? 'Agregar tarjeta de débito' : 'Add debit card';
  String get addDebitForCashouts => _es
      ? 'Agrega tu tarjeta de débito para retiros instantáneos.'
      : 'Add your debit card for instant cashouts.';
  String get cardNumberLabel => _es ? 'Número de tarjeta' : 'Card number';
  String get cardholderNameLabel =>
      _es ? 'Nombre del titular' : 'Cardholder name';
  String get addCardButton => _es ? 'Agregar tarjeta' : 'Add card';
  String get removeLabel => _es ? 'Eliminar' : 'Remove';
  String get payoutMethodRemoved =>
      _es ? 'Método de pago eliminado' : 'Payout method removed';
  String get failedToRemoveMethod =>
      _es ? 'Error al eliminar método' : 'Failed to remove method';

  // ── Schedule validation ────────────────────────────────────────────────────
  String get scheduleTooSoon => _es
      ? 'Selecciona un horario con al menos 30 minutos de anticipación.'
      : 'Please select a time at least 30 minutes from now.';

  // ── Account Deletion ──────────────────────────────────────────────────────
  String get deleteAccountProcessing => _es
      ? 'Tu cuenta será procesada y eliminada junto con toda tu información en un lapso de 1 semana.'
      : 'Your account will be processed and deleted along with all your information within 1 week.';
  String get deleteAccountQuestion => _es
      ? '¿Estás seguro de que quieres eliminar tu cuenta?'
      : 'Are you sure you want to delete your account?';
  String get sure => _es ? 'Seguro' : 'Sure';
  String get cancelDeletion => _es ? 'Cancelar eliminación' : 'Cancel Deletion';

  // ── Manage Account ──
  String get photoUpdated => _es ? 'Foto actualizada' : 'Photo updated';
  String get maxChangesReached =>
      _es ? 'Máximo de cambios alcanzado (3)' : 'Maximum changes reached (3)';
  String get emailUpdated => _es ? 'Correo actualizado' : 'Email updated';
  String get phoneUpdated => _es ? 'Teléfono actualizado' : 'Phone updated';
  String get nameCannotBeChanged =>
      _es ? 'El nombre no se puede cambiar' : 'Name cannot be changed';
  String get locked => _es ? 'Bloqueado' : 'Locked';
  String get changesSaved => _es ? 'Cambios guardados' : 'Changes saved';

  // ── Ride offer card ──
  String get plusTips => _es ? '+ Propinas' : '+ Tips';
  String offerHourlyRate(String amount) => _es
      ? '\$$amount/h estimado por este viaje'
      : '\$$amount/hr est. rate for this ride';

  /// The same figure as [offerHourlyRate] with the sentence stripped, for
  /// the Dynamic Island, where the full phrase has nowhere to go.
  String offerHourlyRateShort(String amount) =>
      _es ? '\$$amount/h' : '\$$amount/hr';

  /// Minutes, but hours once there are 60 of them. "78 min" is a number
  /// the driver has to divide in their head while a car is waiting.
  String offerDuration(int minutes) {
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h h' : '$h h $m min';
  }

  String offerAway(int minutes, String miles) => _es
      ? '${offerDuration(minutes)} ($miles mi) de distancia'
      : '${offerDuration(minutes)} ($miles mi) away';
  String offerTrip(int minutes, String miles) => _es
      ? '${offerDuration(minutes)} ($miles mi) de viaje'
      : '${offerDuration(minutes)} ($miles mi) trip';
  String get changesUsed => _es ? 'cambios usados' : 'changes used';
  String get errorOccurred => _es ? 'Ocurrió un error' : 'An error occurred';
  String get deleteAccountTitle => _es ? 'Eliminar Cuenta' : 'Delete Account';
  String get deleteAccountMsg => _es
      ? 'Tu cuenta será procesada y eliminada junto con toda tu información en un lapso de 1 semana. ¿Estás seguro?'
      : 'Your account will be processed and deleted along with all your information within 1 week. Are you sure?';
  String get sureButton => _es ? 'Seguro' : 'Sure';

  // ── Edit Address ──
  String get homeAddress => _es ? 'Dirección de casa' : 'Home Address';
  String get workAddress => _es ? 'Dirección de trabajo' : 'Work Address';
  String get enterHomeAddress =>
      _es ? 'Ingresa tu dirección de casa' : 'Enter your home address';
  String get enterWorkAddress =>
      _es ? 'Ingresa tu dirección de trabajo' : 'Enter your work address';
  String get addressSaved => _es ? 'Dirección guardada' : 'Address saved';

  // ── Siri Shortcuts ──
  String get siriGoOnlineDesc => _es
      ? '"Hey Siri, ponme en línea en Cruise"'
      : '"Hey Siri, go online on Cruise"';
  String get siriGoOfflineDesc => _es
      ? '"Hey Siri, desconéctame de Cruise"'
      : '"Hey Siri, go offline on Cruise"';
  String get checkEarnings => _es ? 'Ver Ganancias' : 'Check Earnings';
  String get siriCheckEarningsDesc => _es
      ? '"Hey Siri, ¿cuánto gané hoy?"'
      : '"Hey Siri, how much did I earn today?"';
  String get navigateHome => _es ? 'Navegar a Casa' : 'Navigate Home';
  String get siriNavigateHomeDesc =>
      _es ? '"Hey Siri, llévame a casa"' : '"Hey Siri, take me home"';
  String get siriShortcutsInfo => _es
      ? 'Configura comandos de voz personalizados para acciones rápidas mientras conduces.'
      : 'Set up custom voice commands for quick actions while driving.';

  // ── Communication ──
  String get pushNotificationsDesc => _es
      ? 'Recibir alertas de viaje en tiempo real'
      : 'Receive real-time trip alerts';
  String get emailNotifications =>
      _es ? 'Notificaciones por Correo' : 'Email Notifications';
  String get emailNotificationsDesc => _es
      ? 'Resúmenes y actualizaciones por correo'
      : 'Summaries and updates via email';
  String get smsNotifications =>
      _es ? 'Notificaciones SMS' : 'SMS Notifications';
  String get smsNotificationsDesc =>
      _es ? 'Alertas de texto importantes' : 'Important text alerts';
  String get promotionsDesc2 =>
      _es ? 'Ofertas y bonos especiales' : 'Special offers and bonuses';

  // ── Navigation ──
  String get defaultMapApp =>
      _es ? 'Aplicación de mapa predeterminada' : 'Default Map App';
  String get routePreferences =>
      _es ? 'Preferencias de ruta' : 'Route Preferences';
  String get avoidTolls => _es ? 'Evitar peajes' : 'Avoid Tolls';
  String get avoidHighways => _es ? 'Evitar autopistas' : 'Avoid Highways';

  // ── Sounds & Voice ──
  String get volumeLevel => _es ? 'Nivel de volumen' : 'Volume Level';
  String get tripRequestSounds =>
      _es ? 'Sonidos de solicitud de viaje' : 'Trip Request Sounds';
  String get tripRequestSoundsDesc => _es
      ? 'Alerta cuando llega un viaje nuevo'
      : 'Alert when a new trip arrives';
  String get navigationVoice => _es ? 'Voz de navegación' : 'Navigation Voice';
  String get navigationVoiceDesc => _es
      ? 'Indicaciones por voz paso a paso'
      : 'Step-by-step voice directions';
  String get messageSounds => _es ? 'Sonidos de mensajes' : 'Message Sounds';
  String get messageSoundsDesc => _es
      ? 'Alertas de chat y mensajes de pasajeros'
      : 'Chat and passenger message alerts';

  // ── Earnings ──
  String get totalEarnings => _es ? 'Ganancias Totales' : 'Total Earnings';
  String get onlineHours => _es ? 'Horas en línea' : 'Online Hours';
  String get tipsLabel => _es ? 'Propinas' : 'Tips';
  String get earningsChart => _es ? 'Gráfico de Ganancias' : 'Earnings Chart';
  String get recentTransactions =>
      _es ? 'Transacciones Recientes' : 'Recent Transactions';
  String get noEarningsYet => _es ? 'Aún no hay ganancias' : 'No earnings yet';

  // ── Support Chat ──
  String get endChat => _es ? 'Finalizar Chat' : 'End Chat';
  String get chatEnded => _es ? 'Chat finalizado' : 'Chat ended';
  String get endChatConfirm => _es
      ? '¿Estás seguro de que deseas finalizar este chat?'
      : 'Are you sure you want to end this chat?';
  String get chatClosed => _es ? 'Chat cerrado' : 'Chat closed';
  String get supervisorConnected =>
      _es ? 'Supervisor conectado' : 'Supervisor connected';
  String get automatedSystem =>
      _es ? 'Sistema automatizado' : 'Automated system';
  String get processingRequest =>
      _es ? 'Procesando solicitud...' : 'Processing request...';
  String get describeYourProblem =>
      _es ? 'Describe tu problema...' : 'Describe your issue...';
  String get writeToStart =>
      _es ? 'Escribe tu mensaje para iniciar' : 'Write your message to start';
  String get thisChatClosed =>
      _es ? 'Este chat ha sido cerrado.' : 'This chat has been closed.';
  String get startNewChat => _es ? 'Iniciar nuevo chat' : 'Start new chat';
  String get supportLineUnavailable => _es
      ? 'Línea de soporte no disponible en este momento'
      : 'Support line not available at this time';

  // ── Document type picker ──
  String get selectDocumentType =>
      _es ? 'Selecciona tipo de documento' : 'Select Document Type';
  String get chooseDocToScan => _es
      ? 'Elige qué documento quieres escanear'
      : 'Choose which document to scan';
  String get driversLicense =>
      _es ? 'Licencia de conducir' : "Driver's License";
  String get governmentId => _es ? 'Identificación oficial' : 'Government ID';
  String get passport => _es ? 'Pasaporte' : 'Passport';
  String get frontAndBack => _es ? 'Frente y dorso' : 'Front & Back';
  String get frontOnly => _es ? 'Solo frente' : 'Front Only';

  // ── Document photo guidelines ──
  String get guidelinesLicenseTitle => _es
      ? 'Pautas para tomar la foto de tu licencia de conducir'
      : "Guidelines for taking a photo of your driver's license";
  String get guidelinesGovIdTitle => _es
      ? 'Pautas para tomar la foto de tu identificación oficial'
      : 'Guidelines for taking a photo of your government ID';
  String get guidelinesPassportTitle => _es
      ? 'Pautas para tomar la foto de tu pasaporte'
      : 'Guidelines for taking a photo of your passport';

  String get guidelineLicenseValid => _es
      ? 'Asegúrate de que tu licencia esté vigente y sea válida'
      : 'Make sure your license is current and valid';
  String get guidelineLicensePhysical => _es
      ? 'La imagen que subas debe ser de tu licencia física'
      : 'The image you upload must be of your physical license';
  String get guidelineLicenseCorners => _es
      ? 'Asegúrate de que la foto salga nítida, que no esté borrosa, y que se vean las cuatro esquinas de tu licencia para evitar pasos de verificación adicionales'
      : 'Ensure the photo is clear, not blurry and includes all four corners of your license to avoid additional verification steps';

  String get guidelineGovIdValid => _es
      ? 'Asegúrate de que tu identificación oficial esté vigente y sea válida'
      : 'Make sure your government ID is current and valid';
  String get guidelineGovIdPhysical => _es
      ? 'La imagen que subas debe ser de tu identificación física'
      : 'The image you upload must be of your physical ID';
  String get guidelineGovIdCorners => _es
      ? 'Asegúrate de que la foto salga nítida, que no esté borrosa, y que se vean las cuatro esquinas de tu identificación para evitar pasos de verificación adicionales'
      : 'Ensure the photo is clear, not blurry and includes all four corners of your ID to avoid additional verification steps';

  String get guidelinePassportValid => _es
      ? 'Asegúrate de que tu pasaporte no esté vencido'
      : 'Make sure your passport has not expired and is still valid';
  String get guidelinePassportPhysical => _es
      ? 'La imagen que subas debe ser de tu pasaporte físico'
      : 'The image you upload must be of your physical passport';
  String get guidelinePassportCorners => _es
      ? 'Asegúrate de que la foto salga nítida, que no esté borrosa, y que se vean las cuatro esquinas de la página de datos para evitar pasos de verificación adicionales'
      : 'Ensure the photo is clear, not blurry and includes all four corners of the photo page to avoid additional verification steps';

  // ── Verification steps ──
  String get scanYourDocument =>
      _es ? 'Escanea tu documento' : 'Scan Your Document';
  String get quickDispatchReview => _es ? 'Revisión rápida' : 'Quick Review';
  String get documentsEncrypted => _es
      ? 'Tus documentos están encriptados y almacenados de forma segura'
      : 'Your documents are encrypted and securely stored';

  // ── License scanner extras ──
  String get scanDocument => _es ? 'Escanear documento' : 'Scan Document';
  String get scanPassport => _es ? 'Escanear pasaporte' : 'Scan Passport';
  String get scanId => _es ? 'Escanear identificación' : 'Scan ID';
  String get alignDocumentInstruction => _es
      ? 'Alinea tu documento dentro del marco'
      : 'Align your document within the frame';
  String get documentDetectedTakePhoto => _es
      ? '✓ Documento detectado — presiona el botón para capturar'
      : '✓ Document detected — tap the button to capture';
  String get autoCapturing =>
      _es ? 'Capturando automáticamente...' : 'Auto-capturing...';

  // ── Face liveness extras ──
  String get holdStill => _es ? 'Mantente quieto' : 'Hold Still';
  String get keepFaceCentered =>
      _es ? 'Mantén tu rostro centrado' : 'Keep your face centered';
  String get positionFaceInFrame => _es
      ? 'Sitúa tu cara\ndentro del marco.'
      : 'Position your face\nwithin the frame.';
  String get moveHeadSlowly => _es
      ? 'Mueve lentamente tu cabeza\npara cerrar el círculo.'
      : 'Move your head slowly\nto complete the circle.';
  String get startOver => _es ? 'Volver a empezar' : 'Start Over';
  String get faceVerified => _es ? 'Verificado' : 'Verified';

  // ── Driver Navigation Page ──
  String get estFare => _es ? 'Tarifa est.' : 'Est. fare';

  String get arrivedAtDest =>
      _es ? 'Llegaste al destino' : 'Arrived at destination';
  String get endTrip => _es ? 'FINALIZAR VIAJE' : 'END TRIP';
  String get finishRide => _es ? 'TERMINAR VIAJE' : 'FINISH RIDE';
  String get goHomeLabel => _es ? 'Ir a inicio' : 'Go Home';
  String get muteLabel => _es ? 'Silenciar' : 'Mute';
  String get unmuteLabel => _es ? 'Activar sonido' : 'Unmute';
  String get reportIncident => _es ? 'Reportar incidente' : 'Report incident';
  String get incidentReported =>
      _es ? 'Incidente reportado' : 'Incident reported';
  String get arrivalLabel => _es ? 'llegada' : 'arrival';
  String get remainingLabel => _es ? 'restante' : 'remaining';
  String get resumeNav => _es ? 'Reanudar' : 'Resume';

  /// Tracking map: puts the whole remaining route back on screen after the
  /// rider has panned or pinched.
  String get recenterRoute => _es ? 'Ver ruta' : 'Show route';

  String get verifyYourIdentity =>
      _es ? 'Verifica tu identidad' : 'Verify your identity';

  // ── Driver: add bank account for weekly payouts ──
  String get addBankAccountTitle => _es ? 'Agrega tu banco' : 'Add your bank';
  String get editBankAccountTitle =>
      _es ? 'Edita tu banco' : 'Edit bank account';
  String get editBankAccountSubtitle => _es
      ? 'La cuenta que guardes aquí reemplaza a la anterior.'
      : 'The account you save here replaces the previous one.';
  String get addBankAccountSubtitle => _es
      ? 'Tus ganancias de la semana llegan aquí cada miércoles, sin comisión.'
      : 'Your weekly earnings land here every Wednesday, with no fee.';
  String get accountHolderName =>
      _es ? 'Nombre del titular' : 'Name of account holder';
  String get routingNumberInvalid => _es
      ? 'Ese routing number no es válido'
      : "That routing number isn't valid";
  String get bankFormAddressRequired => _es
      ? 'Dirección completa (calle, ciudad, estado y ZIP)'
      : 'Full address (street, city, state and ZIP)';
  String bankFormMissing(String field) =>
      _es ? 'Te falta: $field' : 'Missing: $field';
  String get bankAccountNumber =>
      _es ? 'Número de cuenta' : 'Bank account number';
  String get reenterAccountNumber =>
      _es ? 'Repite el número de cuenta' : 'Re-enter account number';
  String get accountNumbersDoNotMatch =>
      _es ? 'Los números no coinciden' : "The numbers don't match";
  String get bankNumbersNeverStored => _es
      ? 'Cifrado de extremo a extremo. Tu información bancaria permanece '
          'confidencial.'
      : 'End-to-end encryption. Your banking information remains confidential.';

  /// Shown when the driver is sent to Stripe to finish verifying their
  /// account before a bank can be linked.
  String get verifyIdentityToGetPaid => _es
      ? 'Verifica tu cuenta con Stripe y vuelve para agregar tu banco'
      : 'Verify your account with Stripe, then come back to add your bank';

  /// Shown when the call button cannot dial — no number on the trip, or the
  /// handset has no phone app. Silence there read as a frozen button.
  String get callDriverUnavailable => _es
      ? 'No se puede llamar al conductor ahora mismo'
      : "Can't call the driver right now";

  /// Find-My pickup screen: what the compass arrow is for.
  String get findDriverFollowArrow => _es
      ? 'Encuentra a tu conductor siguiendo la flecha'
      : 'Find your driver by following the arrow';

  // ── Face Liveness Screen (new step keys) ──────────────────────────────────
  String get centerYourFace => _es ? 'Centra tu rostro' : 'Center your face';
  String get turnHeadRight =>
      _es ? 'Gira la cabeza a la derecha' : 'Turn your head right';
  String get turnHeadLeft =>
      _es ? 'Gira la cabeza a la izquierda' : 'Turn your head left';
  String get faceDetected => _es ? 'Rostro detectado' : 'Face detected';
  String get positionYourFace =>
      _es ? 'Coloca tu rostro en el óvalo' : 'Position your face in the oval';
  String get faceFeedbackNoFace => _es
      ? 'No se detecta tu rostro — revisa la iluminación'
      : 'No face detected — check the lighting';
  String get faceFeedbackMoveCloser => _es ? 'Acércate un poco' : 'Move closer';
  String get faceFeedbackMoveAway =>
      _es ? 'Aléjate un poco' : 'Move a little farther';
  String get faceFeedbackCenter =>
      _es ? 'Centra tu rostro en el óvalo' : 'Center your face in the oval';
  String get faceDetectionError => _es
      ? 'La detección de rostro no funciona en este dispositivo — '
          'reinicia e inténtalo de nuevo'
      : "Face detection isn't working on this device — please restart and "
          'try again';
  String get faceCameraPermissionDenied => _es
      ? 'Se necesita acceso a la cámara para verificar tu identidad'
      : 'Camera access is needed to verify your identity';
  String get faceCameraError => _es
      ? 'No se pudo iniciar la cámara — reinicia e inténtalo de nuevo'
      : "The camera couldn't start — please restart and try again";

  // ── Coming Soon ────────────────────────────────────────────────────────────
  String get comingSoon => _es ? 'Próximamente' : 'Coming Soon';

  // ── Vehicle Insurance ──────────────────────────────────────────────────────
  String get vehicleInsuranceValid =>
      _es ? 'Seguro del vehículo válido' : 'Vehicle Insurance Valid';
  String get insuranceExpiredLabel =>
      _es ? 'Seguro vencido' : 'Insurance Expired';
  String get insuranceUpToDate =>
      _es ? 'Seguro al día' : 'Insurance is up to date';
  String get tapToUpdateDocuments =>
      _es ? 'Toca para actualizar documentos' : 'Tap to update documents';
  String get notAssigned => _es ? 'No asignado' : 'Not assigned';
  String get setByDispatch => _es ? 'Asignado por Cruise' : 'Set by Cruise';

  // ── Documents Screen ───────────────────────────────────────────────────────
  String get documentsLockedNote => _es
      ? 'Las actualizaciones de documentos son gestionadas por el equipo de Cruise. Contacta soporte si necesitas actualizar un documento.'
      : 'Document updates are managed by the Cruise team. Contact support if you need to update a document.';

  // ── Sounds Screen ──────────────────────────────────────────────────────────
  String get syncedWithDeviceVolume => _es
      ? 'Sincronizado con el volumen del dispositivo'
      : 'Synced with device volume';
  String get adjustWithPhoneVolumeButtons => _es
      ? 'Ajusta con los botones de volumen de tu teléfono'
      : "Adjust using your phone's volume buttons";

  // ── Opportunities Screen ───────────────────────────────────────────────────
  String get peakHoursBonusTitle =>
      _es ? 'Bono de Horas Pico' : 'Peak Hours Bonus';
  String get peakHoursBonusDesc => _es
      ? 'Gana hasta 2x durante las horas pico de demanda (7-9 AM, 5-8 PM entre semana). El precio dinámico se aplica automáticamente.'
      : 'Earn up to 2x during peak demand hours (7-9 AM, 5-8 PM weekdays). Surge pricing automatically applies.';
  String get weekendWarriorBonusTitle =>
      _es ? 'Guerrero de Fin de Semana' : 'Weekend Warrior';
  String get weekendWarriorBonusDesc => _es
      ? 'Completa 20+ viajes los fines de semana para desbloquear un bono de \$50 cada semana.'
      : 'Complete 20+ trips on weekends to unlock a \$50 bonus each week.';
  String get airportRunsTitle => _es ? 'Viajes al Aeropuerto' : 'Airport Runs';
  String get airportRunsDesc => _es
      ? 'Los viajes al aeropuerto generan tarifas premium. Mantente cerca del aeropuerto para más viajes de alto valor.'
      : 'Airport pickups and drop-offs earn premium fares. Stay near airports for more high-value trips.';
  String get eventSurgeTitle => _es ? 'Surge de Eventos' : 'Event Surge';
  String get eventSurgeDesc => _es
      ? 'Grandes eventos = grandes ganancias. Revisa el mapa para zonas de aumento cerca de conciertos, partidos y festivales.'
      : 'Major events = major earnings. Check the map for surge zones near concerts, games, and festivals.';
  String get consecutiveTripBonusTitle =>
      _es ? 'Bono por Viajes Consecutivos' : 'Consecutive Trip Bonus';
  String get consecutiveTripBonusDesc => _es
      ? 'Acepta 3 viajes seguidos sin desconectarte para ganar un bono extra de \$10.'
      : 'Accept 3 trips in a row without going offline to earn an extra \$10 bonus.';

  // ── Work Hub Screen ────────────────────────────────────────────────────────
  String get rideServicesTitle => _es ? 'Servicio de Viajes' : 'Ride Services';
  String get rideServicesDesc => _es
      ? 'Tu servicio principal. Recoge y deja pasajeros de forma segura y eficiente.'
      : 'Your primary service. Pick up and drop off riders safely and efficiently.';
  String get packageDeliveryTitle =>
      _es ? 'Entrega de Paquetes' : 'Package Delivery';
  String get packageDeliveryDesc => _es
      ? 'Entrega paquetes para negocios locales e individuos.'
      : 'Deliver packages for local businesses and individuals.';
  String get groceryDeliveryTitle =>
      _es ? 'Entrega de Supermercado' : 'Grocery Delivery';
  String get groceryDeliveryDesc => _es
      ? 'Asóciate con supermercados locales para entrega en el mismo día.'
      : 'Partner with local grocery stores for same-day delivery.';
  String get scheduledRidesWorkHubTitle =>
      _es ? 'Viajes Programados' : 'Scheduled Rides';
  String get scheduledRidesWorkHubDesc => _es
      ? 'Acepta viajes pre-programados para ganancias garantizadas en horarios fijos.'
      : 'Accept pre-scheduled rides for guaranteed earnings at set times.';

  // ── Refer Friends Screen ───────────────────────────────────────────────────
  String get referEarn200 => _es ? 'GANA \$200' : 'EARN \$200';
  String get referFriendsSubtitle => _es
      ? 'por cada amigo que se registre y complete sus primeros 50 viajes'
      : 'for every friend who signs up and completes their first 50 rides';
  String get shareInviteLinkBtn =>
      _es ? 'Compartir Enlace de Invitación' : 'Share Invite Link';
  String get referDriverShareText => _es
      ? '¡Conduce con Cruise y gana excelente dinero! Regístrate con mi enlace: https://cruiseinride.com/drive'
      : 'Drive with Cruise and earn great money! Sign up with my link: https://cruiseinride.com/drive';
  String get howItWorksTitle => _es ? 'Cómo funciona' : 'How it works';
  String get howItWorksDesc => _es
      ? '1. Comparte tu enlace de invitación único\n2. Tu amigo se registra y completa sus primeros 50 viajes\n3. Ganas un bono de \$200'
      : '1. Share your unique invite link\n2. Your friend signs up and completes their first 50 rides\n3. You earn \$200 bonus';
  String get noLimitTitle => _es ? 'Sin Límite' : 'No Limit';
  String get noLimitDesc => _es
      ? 'Refiere a tantos amigos como quieras — no hay límite de cuánto puedes ganar.'
      : "Refer as many friends as you want — there's no cap on how much you can earn.";

  // ── Driver Referral Screen (live, end-to-end) ──────────────────────────────
  String driverEarnHero(String amount) => _es ? 'GANA $amount' : 'EARN $amount';
  String driverEarnSub(int rides, int days) => _es
      ? 'por cada conductor que refieras y complete sus primeros $rides viajes en $days días'
      : 'for every driver you refer who completes their first $rides rides within $days days';
  String driverShareIntro(String amount) => _es
      ? '¡Conduce con Cruise y gana $amount cuando completes tus primeros viajes!'
      : 'Drive with Cruise and earn $amount when you complete your first rides!';
  String driverShareSteps(int rides) => _es
      ? '1. Regístrate como conductor con mi código\n2. Completa $rides viajes\n3. Tu referidor gana un bono'
      : '1. Sign up as a driver with my code\n2. Complete $rides rides\n3. Your referrer earns a bonus';
  String get driverShareSubject =>
      _es ? 'Conduce con Cruise' : 'Drive with Cruise';
  String get driverHowStep1 => _es
      ? 'Comparte tu código único con otros conductores.'
      : 'Share your unique code with other drivers.';
  String driverHowStep2(int rides, int days) => _es
      ? 'Se registra como conductor con tu código y completa $rides viajes en $days días.'
      : 'They sign up as a driver with your code and complete $rides rides within $days days.';
  String driverHowStep3(String amount) => _es
      ? 'Ganas $amount, agregado a tu balance pendiente y disponible en tu próximo retiro.'
      : 'You earn $amount, added to your pending balance and available in your next payout.';
  String get yourCode => _es ? 'TU CÓDIGO' : 'YOUR CODE';
  String get yourReferrals => _es ? 'TUS REFERIDOS' : 'YOUR REFERRALS';
  String get earnedLabel => _es ? 'Ganado' : 'Earned';
  String get pendingLabel => _es ? 'Pendiente' : 'Pending';
  String get referralsLabel => _es ? 'Referidos' : 'Referrals';
  String get statusPaid => _es ? 'PAGADO' : 'PAID';
  String get statusExpired => _es ? 'EXPIRADO' : 'EXPIRED';
  String get statusInProgress => _es ? 'EN PROGRESO' : 'IN PROGRESS';
  String get ridesLabel => _es ? 'viajes' : 'rides';

  // ── Rider Invite Friends Screen (2026-08-16 redesign) ──────────────────────
  // inviteFriendsTitle already exists below ('Invitar Amigos' / 'Invite
  // Friends') — reused, not duplicated.
  String referPendingBonusTitle(String amount) =>
      _es ? '🎁 Tienes \$$amount esperándote' : '🎁 You have \$$amount waiting';
  String referPendingBonusSub(int trips, String minFare) => _es
      ? 'Completa $trips viajes de \$$minFare+ y son tuyos.'
      : 'Complete $trips rides of \$$minFare+ and they are yours.';
  String get cruiseCashLabel => _es ? 'Cruise Cash' : 'Cruise Cash';
  String lifetimeEarned(String amount) =>
      _es ? 'Total ganado: $amount' : 'Lifetime earned: $amount';
  String get transferLabel => _es ? 'Transferir' : 'Transfer';
  String get copyLabel => _es ? 'COPIAR' : 'COPY';
  String get shareInviteLabel => _es ? 'Compartir invitación' : 'Share invite';
  String get referStep1Title => _es ? 'Comparte tu código' : 'Share your code';
  String get referStep1Body => _es
      ? 'Mándaselo a tus amigos por WhatsApp, SMS o cualquier app.'
      : 'Send it to friends via WhatsApp, SMS or any app.';
  String get referStep2Title => _es ? 'Tu amigo viaja' : 'Your friend rides';
  String referStep2Body(int trips, String minFare) => _es
      ? 'Se registra con tu código y completa $trips viajes de \$$minFare+.'
      : 'They sign up with your code and complete $trips rides of \$$minFare+.';
  String referStep3Title(String amount) =>
      _es ? 'Los dos ganan \$$amount' : 'You both earn \$$amount';
  String get referStep3Body => _es
      ? 'Cruise Cash al instante para los dos. Úsalo en cualquier viaje o transfiérelo.'
      : 'Instant Cruise Cash for both. Spend it on any ride or transfer it.';
  String get gotInviteCode =>
      _es ? '¿Tienes un código de invitación?' : 'Got an invite code?';
  String get redeemLabel => _es ? 'USAR' : 'REDEEM';
  String linkedToName(String name) =>
      _es ? '¡Ahora estás vinculado a $name!' : "You're now linked to $name!";
  String get codeRedeemed => _es ? '¡Código aplicado!' : 'Code redeemed!';
  String qualifiedOfTotal(int qualified, int total) => _es
      ? '$qualified de $total calificados'
      : '$qualified of $total qualified';
  String get noReferralsYet =>
      _es ? 'Aún no tienes referidos' : 'No referrals yet';
  String get earnedBadge => _es ? 'GANADO' : 'EARNED';
  String get recentActivityLabel =>
      _es ? 'Actividad reciente' : 'Recent activity';
  String get txReferralBonus => _es ? 'Bono de referido' : 'Referral bonus';
  String get txAppliedToRide => _es ? 'Aplicado a un viaje' : 'Applied to ride';
  String get txTransferReceived =>
      _es ? 'Transferencia recibida' : 'Transfer received';
  String get txTransferSent => _es ? 'Transferencia enviada' : 'Transfer sent';
  String get txAdjustment => _es ? 'Ajuste' : 'Adjustment';
  String get shareSheetFailed => _es
      ? 'No se pudo abrir el menú de compartir. Copia tu código.'
      : 'Could not open share sheet. Try copying your code instead.';
  String get referralCodeOptional =>
      _es ? 'Código de referido (opcional)' : 'Referral code (optional)';
  String get driverWelcomeBonusNote => _es
      ? 'Gana \$25 al completar tus primeros 2 viajes'
      : 'Earn \$25 after your first 2 rides';

  // ── Driver referral milestones (2026-08-16) ─────────────────────────────────
  String driverEarnSubMilestones(
          String m1Amount, int m1Rides, String m2Amount, int m2Rides) =>
      _es
          ? 'Gana $m1Amount cuando tu referido complete $m1Rides viajes, y $m2Amount más cuando llegue a $m2Rides'
          : 'Earn $m1Amount when your referral completes $m1Rides rides, plus $m2Amount more when they reach $m2Rides';
  String driverHowStep2Milestones(
          String m1Amount, int m1Rides, String m2Amount, int m2Rides) =>
      _es
          ? 'Se registra como conductor con tu código. A los $m1Rides viajes ganas $m1Amount; a los $m2Rides, $m2Amount más.'
          : 'They sign up as a driver with your code. At $m1Rides rides you earn $m1Amount; at $m2Rides, $m2Amount more.';
  String driverHowWelcomeBonus(String amount, int rides) => _es
      ? 'Tu referido también gana: $amount al completar sus primeros $rides viajes.'
      : 'Your referral wins too: $amount after their first $rides rides.';
  String driverShareWelcome(String amount, int rides) => _es
      ? '🚗 ¡Conduce con Cruise! Regístrate con mi código y gana $amount tras tus primeros $rides viajes.'
      : '🚗 Drive with Cruise! Sign up with my code and earn $amount after your first $rides rides!';
  // The shared message is invitee-centered: what the REFERRER earns is
  // never in it (the old "I earn $50 when you…" line died 2026-10-22).
  String driverShareCodeLine(String code) =>
      _es ? 'Código: $code' : 'Code: $code';
  String get statusMilestone1 => _es ? 'HITO 1 PAGADO' : 'MILESTONE 1 PAID';
  String get driverReferralWinsTitle =>
      _es ? 'TU REFERIDO GANA' : 'YOUR REFERRAL WINS';
  String get driverYouEarnTitle => _es ? 'TÚ GANAS' : 'YOU EARN';
  String driverAfterFirstRides(int rides) => _es
      ? 'tras sus primeros $rides viajes'
      : 'after their first $rides rides';
  String driverAtRides(int rides) =>
      _es ? 'a los $rides viajes' : 'at $rides rides';
  String get shareReferralLinkBtn =>
      _es ? 'Compartir enlace de referido' : 'Share Referral Link';

  // ── Driver referrals: invite link + My Referrals page (2026-10-22) ───────────
  String get referralInvitationApplied => _es
      ? '¡Invitación de referido aplicada exitosamente!'
      : 'Referral invitation applied successfully!';
  String get myReferralsTitle => _es ? 'Mis Referidos' : 'My Referrals';
  String driversJoinedCount(int n) => _es ? '$n conductores' : '$n Drivers';
  String referralJoined(String date) =>
      _es ? 'Se unió el $date' : 'Joined $date';
  String referralExpires(String date) =>
      _es ? 'Expira el $date' : 'Expires $date';
  String get paidLabel => _es ? 'Pagado' : 'Paid';
  String get swipeToSeeReferrals =>
      _es ? 'Desliza para ver tus referidos' : 'Swipe to see your referrals';
  String get driverHowShareTitle =>
      _es ? 'Comparte tu código' : 'Share Your Code';
  String get driverHowSignupTitle => _es ? 'Se registran' : 'They Sign Up';
  String get driverHowRidesTitle =>
      _es ? 'Completan viajes' : 'They Complete Rides';
  String get driverHowPaidTitle => _es ? 'Recibes el pago' : 'You Get Paid';
  String get driverHowSignupDesc => _es
      ? 'Se registran como conductor usando tu código.'
      : 'They register as a driver using your code.';

  // ── Driver Insurance Screen ────────────────────────────────────────────────
  String get cruiseDriverProtectionTitle =>
      _es ? 'Protección para Conductores Cruise' : 'Cruise Driver Protection';
  String get cruiseDriverProtectionDesc => _es
      ? 'Estás cubierto desde el momento en que aceptas una solicitud de viaje hasta que el viaje se completa.'
      : "You're covered from the moment you accept a ride request until the trip is completed.";
  String get liabilityCoverageTitle =>
      _es ? 'Cobertura de Responsabilidad' : 'Liability Coverage';
  String get liabilityCoverageDesc => _es
      ? 'Hasta \$1,000,000 en cobertura de responsabilidad a terceros durante un viaje.'
      : 'Up to \$1,000,000 in third-party liability coverage while on a trip.';
  String get collisionCoverageTitle =>
      _es ? 'Cobertura de Colisión' : 'Collision Coverage';
  String get collisionCoverageDesc => _es
      ? 'Cobertura de daños al vehículo durante un viaje activo, sujeto a deducible.'
      : 'Vehicle damage coverage while on an active trip, subject to deductible.';
  String get uninsuredMotoristTitle =>
      _es ? 'Motorista No Asegurado' : 'Uninsured Motorist';
  String get uninsuredMotoristDesc => _es
      ? 'Protección contra conductores no asegurados o insuficientemente asegurados durante viajes activos.'
      : 'Protection against uninsured or underinsured drivers during active trips.';
  String get personalInsuranceTitle =>
      _es ? 'Seguro Personal' : 'Personal Insurance';
  String get personalInsuranceDesc => _es
      ? 'Recuerda: debes mantener tu propio seguro de auto personal para conducir con Cruise.'
      : 'Remember: you must maintain your own personal auto insurance to drive with Cruise.';

  // ── Tax Info Screen ────────────────────────────────────────────────────────
  String get taxDocumentsTitle => _es ? 'Documentos Fiscales' : 'Tax Documents';
  String get taxDocumentsDesc => _es
      ? 'Tus formularios fiscales 1099 estarán disponibles aquí al final del año fiscal si ganaste más de \$600.'
      : 'Your 1099 tax forms will be available here at the end of the tax year if you earned more than \$600.';
  String get earningsSummaryTitle =>
      _es ? 'Resumen de Ganancias' : 'Earnings Summary';
  String get earningsSummaryDesc => _es
      ? 'Ve y descarga tu resumen de ganancias anual para la declaración de impuestos.'
      : 'View and download your annual earnings summary for tax filing purposes.';
  String get deductibleExpensesTitle =>
      _es ? 'Gastos Deducibles' : 'Deductible Expenses';
  String get deductibleExpensesDesc => _es
      ? 'Rastrea millaje, gasolina, mantenimiento y otros gastos que podrían ser deducibles de impuestos.'
      : 'Track mileage, gas, maintenance, and other expenses that may be tax deductible.';
  String get taxTipsTitle => _es ? 'Consejos Fiscales' : 'Tax Tips';
  String get taxTipsDesc => _es
      ? 'Como contratista independiente, puede que necesites pagar impuestos estimados trimestrales. Consulta a un profesional fiscal.'
      : 'As an independent contractor, you may need to pay quarterly estimated taxes. Consult a tax professional.';

  // ── Plus Card Screen ───────────────────────────────────────────────────────
  String get instantEarningsAccessTitle =>
      _es ? 'Acceso Instantáneo a Ganancias' : 'Instant Earnings Access';
  String get instantEarningsAccessDesc => _es
      ? 'Recibe tus ganancias instantáneamente después de cada viaje — sin esperar pagos semanales.'
      : 'Get your earnings instantly after every trip — no waiting for weekly payouts.';
  String get cashBackRewardsTitle =>
      _es ? 'Recompensas de Cashback' : 'Cash Back Rewards';
  String get cashBackRewardsDesc => _es
      ? 'Gana 3% de cashback en gasolina, 2% en mantenimiento de auto, y 1% en todo lo demás.'
      : 'Earn 3% cash back on gas, 2% on car maintenance, and 1% on everything else.';
  String get noAnnualFeeTitle => _es ? 'Sin Cuota Anual' : 'No Annual Fee';
  String get noAnnualFeeDesc => _es
      ? 'La Tarjeta Cruise Plus no tiene cuotas anuales. Solo conduce y gana.'
      : 'The Cruise Plus Card has zero annual fees. Just drive and earn.';

  // ── Learning Center Screen ─────────────────────────────────────────────────
  String get lcGettingStartedTitle =>
      _es ? 'Primeros Pasos' : 'Getting Started';
  String get lcGettingStartedSubtitle => _es
      ? 'Todo lo que necesitas saber sobre tus primeros viajes con Cruise.'
      : 'Everything you need to know about your first trips with Cruise.';
  String get lcGettingStarted1 => _es
      ? 'Descarga la app de Conductor de Cruise y asegúrate de que tu cuenta esté completamente aprobada.'
      : 'Download the Cruise Driver app and make sure your account is fully approved.';
  String get lcGettingStarted2 => _es
      ? 'Configura tu disponibilidad — toca "Conectarse" para empezar a recibir solicitudes de viaje.'
      : 'Set your availability — tap "Go Online" to start receiving ride requests.';
  String get lcGettingStarted3 => _es
      ? 'Mantén tu teléfono cargado y el GPS habilitado en todo momento mientras conduces.'
      : 'Keep your phone charged and GPS enabled at all times while driving.';
  String get lcGettingStarted4 => _es
      ? 'Tu primer viaje: acepta la solicitud, navega hacia la recogida, saluda al pasajero profesionalmente.'
      : 'Your first ride: accept the request, navigate to pickup, greet the rider professionally.';
  String get lcGettingStarted5 => _es
      ? 'Completa el viaje y califica a tu pasajero. Las ganancias se acreditan a tu cuenta instantáneamente.'
      : 'Complete the ride and rate your rider. Earnings are credited to your account instantly.';
  String get lcNavTipsTitle =>
      _es ? 'Consejos de Navegación' : 'Navigation Tips';
  String get lcNavTipsSubtitle => _es
      ? 'Usa apps de GPS efectivamente, aprende sobre rutas preferidas y maneja desvíos.'
      : 'Use GPS apps effectively, learn about preferred routes, and handle detours.';
  String get lcNavTip1 => _es
      ? 'Configura tu app de navegación preferida en Configuración → Navegación.'
      : 'Set your preferred navigation app under Settings → Navigation.';
  String get lcNavTip2 => _es
      ? 'Siempre sigue la ruta sugerida a menos que el pasajero solicite un camino específico.'
      : 'Always follow the suggested route unless the rider requests a specific path.';
  String get lcNavTip3 => _es
      ? 'Para desvíos por tráfico, recalcula en tu app de navegación y notifica al pasajero.'
      : 'For detours due to traffic, re-route through your navigation app and notify the rider.';
  String get lcNavTip4 => _es
      ? 'Recogidas en el aeropuerto: sigue los letreros del terminal y espera en la zona de rideshare designada.'
      : 'Airport pickups: follow terminal signs and wait in the designated rideshare pickup zone.';
  String get lcNavTip5 => _es
      ? 'Evita giros en U en calles transitadas — da vuelta a la derecha para una navegación más segura.'
      : 'Avoid U-turns on busy roads — make a right block instead for safer navigation.';
  String get lcRiderCommTitle =>
      _es ? 'Comunicación con Pasajeros' : 'Rider Communication';
  String get lcRiderCommSubtitle => _es
      ? 'Mejores prácticas para saludar pasajeros, manejar solicitudes especiales y obtener calificaciones de 5 estrellas.'
      : 'Best practices for greeting riders, handling special requests, and earning 5-star ratings.';
  String get lcRiderComm1 => _es
      ? 'Saluda a los pasajeros amablemente: "Hola, soy [nombre], vamos a [destino]."'
      : 'Greet riders warmly: "Hi, I\'m [name], headed to [destination]."';
  String get lcRiderComm2 => _es
      ? 'Pregunta si tienen una ruta preferida o preferencia musical.'
      : 'Ask if they have a preferred route or music preference.';
  String get lcRiderComm3 => _es
      ? "Mantén la conversación ligera — sigue el ritmo del pasajero. Algunos prefieren viajes en silencio."
      : "Keep conversation light — follow the rider's lead. Some prefer quiet rides.";
  String get lcRiderComm4 => _es
      ? 'Para solicitudes especiales (paradas extra, espera), comunica claramente y actualiza la app.'
      : 'For special requests (extra stops, waiting), communicate clearly and update the app.';
  String get lcRiderComm5 => _es
      ? 'Termina el viaje profesionalmente: "¡Gracias por viajar con Cruise, que tengas un excelente día!"'
      : 'End the ride professionally: "Thanks for riding with Cruise, have a great day!"';
  String get lcSafetyTitle =>
      _es ? 'Protocolos de Seguridad' : 'Safety Protocols';
  String get lcSafetySubtitle => _es
      ? 'Sabe qué hacer en emergencias, accidentes y situaciones incómodas.'
      : 'Know what to do in emergencies, accidents, and uncomfortable situations.';
  String get lcSafety1 => _es
      ? 'Emergencia: detente de forma segura y llama al 911. Toca el botón SOS en la app para alertar a Cruise.'
      : 'Emergency: pull over safely and call 911. Tap the SOS button in the app to alert Cruise.';
  String get lcSafety2 => _es
      ? 'Accidentes: documenta todo con fotos. Reporta a través de la app dentro de 24 horas.'
      : 'Accidents: document everything with photos. Report through the app within 24 hours.';
  String get lcSafety3 => _es
      ? 'Situaciones incómodas: tienes el derecho de terminar cualquier viaje si te sientes inseguro.'
      : 'Uncomfortable situations: you have the right to end any ride if you feel unsafe.';
  String get lcSafety4 => _es
      ? 'Nunca manejes bajo la influencia de alcohol, medicamentos u otras sustancias.'
      : 'Never drive under the influence of alcohol, medication, or other substances.';
  String get lcSafety5 => _es
      ? 'Revisa tu vehículo antes de salir a conducir: frenos, luces, espejos y presión de llantas.'
      : 'Check your vehicle before you start driving: brakes, lights, mirrors, and tire pressure.';
  String get lcMaxEarningsTitle =>
      _es ? 'Maximizar Ganancias' : 'Maximizing Earnings';
  String get lcMaxEarningsSubtitle => _es
      ? 'Consejos pro para encontrar zonas de aumento, horas de manejo óptimas y reducir gastos.'
      : 'Pro tips for finding surge zones, optimal driving hours, and reducing expenses.';
  String get lcMaxEarnings1 => _es
      ? 'Horas pico (7-9 AM y 5-8 PM entre semana) ofrecen hasta 2× de ganancias — prioriza estos horarios.'
      : 'Peak hours (7-9 AM and 5-8 PM weekdays) offer up to 2× earnings — prioritize these.';
  String get lcMaxEarnings2 => _es
      ? 'Noches de fin de semana (Vie/Sáb 10 PM–2 AM) son los períodos de mayor demanda en la mayoría de ciudades.'
      : 'Weekend nights (Fri/Sat 10 PM–2 AM) are the highest demand periods in most cities.';
  String get lcMaxEarnings3 => _es
      ? 'Mantente cerca de distritos de entretenimiento populares y centros de tránsito entre viajes.'
      : 'Stay near popular entertainment districts and transit hubs between rides.';
  String get lcMaxEarnings4 => _es
      ? 'Completa 20+ viajes de fin de semana para desbloquear el bono Guerrero de Fin de Semana de \$50.'
      : 'Complete 20+ weekend trips to unlock the \$50 Weekend Warrior bonus.';
  String get lcMaxEarnings5 => _es
      ? 'Rastrea tus gastos: gasolina, mantenimiento y comisiones de la app suelen ser deducibles de impuestos.'
      : 'Track your expenses: gas, maintenance, and app fees are often tax deductible.';
  String get lcVehicleMaintenanceTitle =>
      _es ? 'Mantenimiento del Vehículo' : 'Vehicle Maintenance';
  String get lcVehicleMaintenanceSubtitle => _es
      ? 'Mantén tu auto en óptimas condiciones con horarios de mantenimiento y consejos de cuidado.'
      : 'Keep your car in top shape with maintenance schedules and care tips.';
  String get lcVehicleMaintenance1 => _es
      ? 'Cambio de aceite cada 5,000 millas o según lo recomiende el fabricante de tu vehículo.'
      : 'Oil change every 5,000 miles or as recommended by your vehicle manufacturer.';
  String get lcVehicleMaintenance2 => _es
      ? 'Rotación de llantas cada 6,000–8,000 millas. Revisa la presión semanalmente.'
      : 'Tire rotation every 6,000–8,000 miles. Check pressure weekly.';
  String get lcVehicleMaintenance3 => _es
      ? 'Mantén el interior limpio — aspira semanalmente y usa un aromatizante de auto.'
      : 'Keep the interior clean — vacuum weekly and use a car freshener.';
  String get lcVehicleMaintenance4 => _es
      ? 'Reemplaza el filtro de aire de cabina cada 15,000–25,000 millas para un viaje con olor fresco.'
      : 'Replace cabin air filter every 15,000–25,000 miles for a fresh-smelling ride.';
  String get lcVehicleMaintenance5 => _es
      ? 'Mantén la inspección del vehículo y los documentos de seguro actualizados en la app Cruise.'
      : 'Keep vehicle inspection and insurance documents up to date in the Cruise app.';

  // ── New Driver Instructions Screen ────────────────────────────────────────
  String get newDriverWelcomeTitle =>
      _es ? '¡Bienvenido a Cruise!' : 'Welcome to Cruise!';
  String get youreApprovedTitle =>
      _es ? '¡Estás Aprobado!' : "You're Approved!";
  String get threeThingsToDo => _es
      ? 'Aquí hay 3 cosas que hacer antes de tu primer viaje'
      : 'Here are 3 things to do before your first ride';
  String get verifyDocumentsTitle =>
      _es ? 'Verifica tus documentos' : 'Verify your documents';
  String get verifyDocumentsBody => _es
      ? "Asegúrate de que tu Licencia de Conducir, Seguro del Vehículo y Registro estén subidos y aprobados en la sección de Documentos. Mantenlos actualizados — los documentos vencidos suspenderán tu cuenta."
      : "Make sure your Driver's License, Vehicle Insurance, and Registration are uploaded and approved in the Documents section. Keep them up to date — expired documents will suspend your account.";
  String get setupNavigationTitle =>
      _es ? 'Configura tu navegación' : 'Set up your navigation';
  String get setupNavigationBody => _es
      ? 'Ve a Configuración → Navegación y selecciona tu app de mapas preferida (Cruise Maps, Google Maps, Apple Maps o Waze). Esta es la app que se abrirá cuando aceptes un viaje.'
      : 'Go to Settings → Navigation and select your preferred map app (Cruise Maps, Google Maps, Apple Maps, or Waze). This is the app that will open when you accept a ride.';
  String get goOnlineAndEarnTitle =>
      _es ? 'Conéctate y gana' : 'Go online and earn';
  String get goOnlineAndEarnBody => _es
      ? 'Toca "Conectarse" en la pantalla principal para empezar a recibir solicitudes de viaje. Conduce durante las horas pico (7–9 AM y 5–8 PM entre semana) para ganancias máximas. ¡Completa tu primer viaje y recibe el pago instantáneamente!'
      : 'Tap "Go Online" on the home screen to start receiving ride requests. Drive during peak hours (7–9 AM and 5–8 PM weekdays) for maximum earnings. Complete your first ride and get paid instantly!';
  String get letsGoBtn => _es ? '¡Vamos!' : "Let's Go!";

  // ── About Screen ───────────────────────────────────────────────────────────
  String get shareAppText => _es
      ? '¡Mira Cruise — la mejor experiencia de viaje! 🚗\nhttps://cruiseinride.com/download'
      : 'Check out Cruise - the best ride experience! 🚗\nhttps://cruiseinride.com/download';

  // ── Driver Trip Accept Screen ──
  String get tripCompleted => _es ? 'Viaje Finalizado' : 'Trip Completed';
  String get continueBtn => _es ? 'Continuar' : 'Continue';
  String get directions => _es ? 'Direcciones' : 'Directions';
  String get cancelBtn => _es ? 'Cancelar' : 'Cancel';
  String get noJustReport => _es ? 'No, solo reportar' : 'No, just report';
  String get yesCall911 => _es ? 'Sí, llamar al 911' : 'Yes, call 911';
  String get reportSent => _es
      ? 'Reporte enviado. El equipo lo revisará.'
      : 'Report sent. The team will review it.';
  String get reportError =>
      _es ? 'Error al enviar reporte' : 'Error sending report';
  String get pickupAddressProblem =>
      _es ? 'Problema con dirección de recogida' : 'Pickup address problem';
  String get dropoffAddressProblem =>
      _es ? 'Problema con dirección de destino' : 'Dropoff address problem';
  String get tripProblem => _es ? 'Problema con el viaje' : 'Trip problem';
  String get safetyCenter => _es ? 'Centro de seguridad' : 'Safety Center';

  /// One panel for the two header buttons the trip screen used to carry
  /// separately — emergency/safety on top, support below.
  String get safetyAndSupport =>
      _es ? 'Seguridad y soporte' : 'Safety & Support';
  String get safetyAndSupportSubtitle => _es
      ? 'Emergencias, reportes y ayuda con el viaje'
      : 'Emergency, reports and trip help';
  String get openAppleMaps =>
      _es ? 'Abrir en Apple Maps' : 'Open in Apple Maps';
  String get openGoogleMaps =>
      _es ? 'Abrir en Google Maps' : 'Open in Google Maps';

  // ── Driver Online / Offers ──
  String get newRideOffer => _es ? 'Nueva oferta de viaje' : 'New Ride Offer';
  // Glass in-app banners (owner spec 2026-11-01) — copy that used to be
  // hard-coded bilingual SnackBars.
  String get riderNoShowCancelledBody => _es
      ? 'El pasajero no apareció — viaje cancelado por no-show.'
      : 'The rider did not show up — trip cancelled as a no-show.';
  String get riderMissedPickupBody => _es
      ? 'No llegaste al punto de recogida a tiempo.'
      : "You didn't reach the pickup point in time.";
  String get riderNotConfirmedStarting => _es
      ? 'El rider no ha confirmado, comenzando viaje...'
      : 'Rider has not confirmed, starting trip...';
  String get resumeNow => _es ? 'Reanudar ahora' : 'Resume Now';
  String get fifteenMin => _es ? '15 min' : '15 min';
  String get thirtyMin => _es ? '30 min' : '30 min';
  String get offerExpired => _es ? 'Oferta expirada' : 'Offer expired';
  String get navigateLabel => _es ? 'NAVEGAR' : 'NAVIGATE';

  // ── Driver Navigation ──
  String get callRider => _es ? 'Llamar al rider' : 'Call Rider';
  String get messageRider => _es ? 'Mensaje al rider' : 'Message Rider';
  String get reportWrongAddress =>
      _es ? 'Reportar dirección incorrecta' : 'Report Wrong Address';
  String get riderNoShow => _es ? 'Rider no apareció' : 'Rider No-Show';
  String get endTripEarly => _es ? 'Terminar viaje temprano' : 'End Trip Early';
  String get resumeLabel => _es ? 'Reanudar' : 'Resume';
  String get exitLabel => _es ? 'Salir' : 'Exit';
  String get mphLabel => _es ? 'mph' : 'mph';
  String get maxLabel => _es ? 'MÁX' : 'MAX';

  // ── Driver Report Dialog ──
  String get pleaseDescribeProblem =>
      _es ? 'Por favor describe el problema' : 'Please describe the problem';

  // ── Driver Action Panel ──
  String get timeLabel => _es ? 'Tiempo' : 'Time';

  // ── Driver Info Card (tracking) ──
  String get phoneNotAvailable =>
      _es ? 'Número no disponible' : 'Phone number not available';

  // ── Home Screen ──
  String get editHomeAddress =>
      _es ? 'Editar dirección de casa' : 'Edit Home address';
  String get editWorkAddress =>
      _es ? 'Editar dirección de trabajo' : 'Edit Work address';
  String get savePlaceN => _es ? 'Guardar lugar' : 'Save Place';
  String get editPlaceN => _es ? 'Editar lugar' : 'Edit Place';

  // ── Help Screen ──
  String get updateEmailOrPhone =>
      _es ? 'Actualizar email o teléfono' : 'Update my email or phone';
  String get safetySection => _es ? 'Seguridad' : 'Safety';
  String get wasInAccident =>
      _es ? 'Tuve un accidente' : 'I was in an accident';
  String get driverMadeUnsafe => _es
      ? 'Mi conductor me hizo sentir inseguro'
      : 'My driver made me feel unsafe';
  String get gpsLocationIssues =>
      _es ? 'Problemas de GPS / ubicación' : 'GPS / location issues';
  String get notReceivingNotifs =>
      _es ? 'No recibo notificaciones' : 'Not receiving notifications';

  // ── Safety Screen ──
  String get quickActions => _es ? 'Acciones rápidas' : 'Quick Actions';
  String get shareTripStatus =>
      _es ? 'Compartir estado del viaje' : 'Share Trip Status';
  String get shareTripSubtitle => _es
      ? 'Envía tu ubicación en tiempo real a un contacto'
      : 'Send your real-time location to a contact';
  String get reportUnsafeRider =>
      _es ? 'Reportar rider inseguro' : 'Report Unsafe Rider';
  String get reportUnsafeSubtitle => _es
      ? 'Reportar comportamiento inseguro'
      : 'Flag unsafe behavior for review';
  String get currentTrip => _es ? 'Viaje actual' : 'Current Trip';
  // The ride chained behind it, in the open navigation panel (owner
  // 2026-11-05, Lyft's "Next ride").
  String get navNextTrip => _es ? 'Próximo viaje' : 'Next Trip';
  String get emergency => _es ? 'Emergencia' : 'Emergency';
  String get call911Help =>
      _es ? 'Llama al 911 para ayuda inmediata' : 'Call 911 for immediate help';
  String get reportIssue => _es ? 'Reportar problema' : 'Report Issue';
  String get call911Emergency => _es ? 'Llamar al 911' : 'Call 911 emergency';
  String get noPhoneContacts => _es
      ? 'No hay números de teléfono en contactos'
      : 'No phone numbers in contacts';
  String get emergencyAlertSent =>
      _es ? 'Alerta de emergencia enviada' : 'Emergency alert sent';
  String get failedSendAlert =>
      _es ? 'Error al enviar alerta' : 'Failed to send alert';
  String get nameHint => _es ? 'Nombre' : 'Name';
  String get phoneNumberHint => _es ? 'Número de teléfono' : 'Phone number';

  // ── Wallet Screen ──
  String get retryBtn => _es ? 'Reintentar' : 'Retry';
  String get manageLabel => _es ? 'Administrar' : 'Manage';
  String get noPaymentMethods => _es
      ? 'No hay métodos de pago configurados'
      : 'No payment methods configured';
  String get addMethodDescription => _es
      ? 'Agrega al menos un método para pagar viajes'
      : 'Add at least one method to pay for rides';

  // ── Saved Addresses ──
  String get searchAddressHint =>
      _es ? 'Buscar dirección...' : 'Search address...';
  String get nameThisPlace => _es ? 'Nombrar este lugar' : 'Name this place';
  String get namePlaceHint =>
      _es ? 'Ej. Gimnasio, Casa de mamá' : 'e.g. Gym, Mom\'s house';
  String get saveBtn => _es ? 'Guardar' : 'Save';
  String get deleteAddress => _es ? '¿Eliminar dirección?' : 'Delete address?';
  String get deleteBtn => _es ? 'Eliminar' : 'Delete';

  // ── Referral Screen ──
  String get passwordCopiedClears => _es
      ? 'Contraseña copiada (se borra del portapapeles en 30 s)'
      : 'Password copied (clipboard clears in 30s)';
  String get codeCopied =>
      _es ? '¡Código copiado!' : 'Code copied to clipboard!';
  String get shareWithFriends =>
      _es ? 'Compartir con amigos' : 'Share with Friends';
  String get applyBtn => _es ? 'Aplicar' : 'Apply';
  String get howItWorks => _es ? 'Cómo funciona' : 'How it works';

  // ── Trip Receipt ──
  String get pickupLabel2 => _es ? 'RECOGIDA' : 'PICKUP';
  String get dropoffLabel2 => _es ? 'DESTINO' : 'DROP-OFF';

  // ── Schedule Picker ──
  String get hourLabel => _es ? 'Hora' : 'Hour';

  // ── Bottom Nav (Driver) ──
  String get homeNav => _es ? 'Inicio' : 'Home';
  String get earningsNav => _es ? 'Ganancias' : 'Earnings';
  String get tripsNav => _es ? 'Viajes' : 'Trips';
  String get accountNav => _es ? 'Cuenta' : 'Account';

  // ── Misc ──
  String get lowLabel => _es ? 'Bajo' : 'Low';
  String get highLabel => _es ? 'Alto' : 'High';
  String get setDefault =>
      _es ? 'Establecer como predeterminado' : 'Set Default';
  String get sendVerificationCode =>
      _es ? 'Enviar código de verificación' : 'Send Verification Code';
  String get emailVerified =>
      _es ? '¡Email verificado exitosamente!' : 'Email verified successfully!';
  String get verifyBtn => _es ? 'Verificar' : 'Verify';
  String get codeResent => _es ? '¡Código reenviado!' : 'Code resent!';
  String get emailOption => _es ? 'Email' : 'Email';
  String get takePhotoSubtitle => _es
      ? 'Usa la cámara para capturar el documento'
      : 'Use camera to capture document';
  String get chooseFromGallerySubtitle =>
      _es ? 'Selecciona una foto existente' : 'Select an existing photo';
  String get couldNotShareTrip =>
      _es ? 'No se pudo compartir el viaje' : 'Could not share trip';

  // ── Additional Hardcoded Strings ──────────────────────────────────────────
  String get reconnecting => _es ? 'Reconectando...' : 'Reconnecting...';
  String get messageFailedToSend => _es
      ? 'No se pudo enviar el mensaje. Revisa tu conexión.'
      : 'Message failed to send. Check your connection.';
  String get waitingForGps =>
      _es ? 'Esperando ubicación GPS...' : 'Waiting for GPS location...';

  // ── Report Dialog ──
  String get reportProblemTitle => _es ? 'Reportar Problema' : 'Report Problem';
  String get helpUsImprove =>
      _es ? 'Ayúdanos a mejorar la app' : 'Help us improve the app';
  String get problemTypeLabel => _es ? 'Tipo de problema' : 'Problem type';
  String get descriptionLabel => _es ? 'Descripción' : 'Description';
  String get appCrashLabel => _es ? 'App se cerró' : 'App crashed';
  String get errorBugLabel => _es ? 'Error/Bug' : 'Error/Bug';
  String get featureRequestLabel => _es ? 'Sugerencia' : 'Suggestion';
  String get complaintLabel => _es ? 'Queja' : 'Complaint';
  String get otherLabel => _es ? 'Otro' : 'Other';
  String get submittingLabel => _es ? 'Enviando...' : 'Submitting...';
  String get submitReport => _es ? 'Enviar Reporte' : 'Submit Report';
  String get reportSentSuccess =>
      _es ? '✓ Reporte enviado. ¡Gracias!' : '✓ Report sent. Thank you!';

  // ── Navigation Panel ──
  String get openInGoogleMaps =>
      _es ? 'ABRIR EN GOOGLE MAPS' : 'OPEN IN GOOGLE MAPS';
  String get passengerFallback => _es ? 'Pasajero' : 'Rider';
  String exitNumberLabel(int n) => _es ? 'Salida $n' : 'Exit $n';

  // ── Driver Earnings ──
  String get payoutSetupFailed => _es
      ? 'No se pudo configurar los pagos. Intenta de nuevo más tarde.'
      : 'Could not set up payments. Please try again later.';
  String get payoutSetupUnavailable => _es
      ? 'Los pagos no están disponibles en este momento. Contacta soporte.'
      : 'Payouts are temporarily unavailable. Contact support.';
  String get couldNotLoadEarnings => _es
      ? 'No se pudieron cargar las ganancias. Toca el ícono para reintentar.'
      : 'Could not load earnings. Tap the icon to retry.';
  String get couldNotLoadPayoutData => _es
      ? 'No se pudieron cargar los datos de pago.'
      : 'Could not load payout data.';
  String get couldNotLoadPaymentMethods => _es
      ? 'No se pudieron cargar los métodos de pago. Toca reintentar.'
      : 'Could not load payment methods. Tap retry.';
  String get configurePayments =>
      _es ? 'Configurar Pagos' : 'Configure Payments';
  String get openingLabel => _es ? 'Abriendo...' : 'Opening...';
  String get failedToSetDefault => _es
      ? 'No se pudo cambiar el método predeterminado'
      : 'Could not change the default method';

  // ── Referral Screen (NEW) ──
  String get inviteFriendsTitle => _es ? 'Invitar Amigos' : 'Invite Friends';
  String get friendsJoined => _es ? 'Amigos unidos' : 'Friends Joined';
  String get bonusEarned => _es ? 'Bonificación ganada' : 'Bonus Earned';
  String get yourReferralCode =>
      _es ? 'Tu Código de Referido' : 'Your Referral Code';
  String get friendsYouveInvited =>
      _es ? 'Amigos que has invitado' : "Friends You've Invited";
  String get shareYourCode => _es ? 'Comparte tu código' : 'Share your code';
  String get friendSignsUp => _es ? 'Tu amigo se registra' : 'Friend signs up';
  String get youBothEarn => _es ? 'Ambos ganan \$10' : 'You both earn \$10';
  String get shareCodeDescription => _es
      ? 'Envía tu código único a tus amigos.'
      : 'Send your unique code to friends.';
  String get friendSignsUpDescription => _es
      ? 'Tu amigo completa su primer viaje.'
      : 'Your friend completes their first ride.';
  String get youBothEarnDescription =>
      _es ? '¡Ambos reciben \$10 de crédito!' : 'You both get \$10 credit!';
  String codeAppliedCredit(String amount) => _es
      ? '🎉 ¡Código aplicado! \$$amount de crédito añadido a tu cuenta.'
      : '🎉 Code applied! \$$amount credit added to your account.';

  // ── Saved Addresses ──
  String get failedToSaveAddress =>
      _es ? 'Error al guardar dirección' : 'Failed to save address';
  String get failedToDelete => _es ? 'Error al eliminar' : 'Failed to delete';

  // ── Driver Promos (labels) ──
  String get surgeZonePromoDesc => _es
      ? '¡Alta demanda en tu zona! Gana más por viaje.'
      : 'High demand in your area! Earn more per trip.';
  String get consecutiveBonusPromoDesc => _es
      ? 'Completa 5 viajes seguidos y gana un bono.'
      : 'Complete 5 trips in a row and earn a bonus.';
  String get peakHoursBonusPromoDesc => _es
      ? 'Maneja entre 5PM–9PM y gana extra.'
      : 'Drive between 5PM–9PM and earn extra.';
  String get nightOwlBonusPromoDesc => _es
      ? 'Maneja entre 11PM–4AM y gana un bono.'
      : 'Drive between 11PM–4AM and earn a bonus.';
  String get weekendWarriorPromoDesc => _es
      ? 'Completa 20 viajes este fin de semana y gana un bono.'
      : 'Complete 20 trips this weekend and earn a bonus.';
  String get airportBonusPromoDesc => _es
      ? 'Gana \$2 extra en cada recogida de aeropuerto.'
      : 'Earn \$2 extra on every airport pickup.';
  String get referralBlitz => _es ? 'Blitz de Referidos' : 'Referral Blitz';
  String get referralBlitzDesc => _es
      ? 'Refiere un nuevo conductor y ambos ganan \$50.'
      : 'Refer a new driver and both earn \$50.';

  // ── Payout Methods ──
  String get completeStripeOnboarding => _es
      ? 'Completa la configuración de Stripe para activar tu cuenta bancaria.'
      : 'Complete Stripe onboarding to activate your bank account.';

  // ── Driver Info Pages ──
  String get keepVehicleSpotless =>
      _es ? 'Mantén tu vehículo impecable' : 'Keep Your Vehicle Spotless';
  String get firstImpressionsMatter =>
      _es ? 'Las primeras impresiones importan' : 'First impressions matter';
  String get cleanInsideOut =>
      _es ? 'Limpio por dentro y por fuera' : 'Clean Inside & Out';
  String get cleanInsideOutBody => _es
      ? 'Lava tu auto regularmente y mantén el interior limpio.'
      : 'Wash your car regularly and keep the interior clean.';
  String get freshComfortable =>
      _es ? 'Fresco y cómodo' : 'Fresh & Comfortable';
  String get freshComfortableBody => _es
      ? 'Mantén la cabina fresca con un aroma agradable.'
      : 'Keep the cabin fresh with a pleasant scent.';
  String get phoneMountCharger =>
      _es ? 'Soporte de teléfono y cargador' : 'Phone Mount & Charger';
  String get phoneMountChargerBody => _es
      ? 'Usa un soporte seguro para tu teléfono y ofrece cargador.'
      : 'Use a secure phone mount and offer a charger.';
  String get professionalAppearance =>
      _es ? 'Apariencia profesional' : 'Professional Appearance';
  String get professionalAppearanceBody => _es
      ? 'Vístete de forma presentable.'
      : 'Dress neatly and professionally.';
  String get driveSafeAlways =>
      _es ? 'Conduce seguro, siempre' : 'Drive Safe, Always';
  String get safetyPriority =>
      _es ? 'La seguridad es tu prioridad #1' : 'Safety is your #1 priority';
  String get obeyTrafficLaws =>
      _es ? 'Obedece las leyes de tránsito' : 'Obey Traffic Laws';
  String get obeyTrafficLawsBody => _es
      ? 'Respeta los límites de velocidad y señales de tránsito.'
      : 'Follow speed limits and traffic signs.';
  String get zeroTolerancePolicy =>
      _es ? 'Política de tolerancia cero' : 'Zero Tolerance Policy';
  String get zeroToleranceBody => _es
      ? 'Nunca conduzcas bajo la influencia del alcohol o drogas.'
      : 'Never drive under the influence of alcohol or drugs.';
  String get stayFocused => _es ? 'Mantente enfocado' : 'Stay Focused';
  String get stayFocusedBody => _es
      ? 'No envíes mensajes mientras conduces.'
      : 'No texting while driving.';
  String get seatbeltRequired =>
      _es ? 'Cinturón de seguridad obligatorio' : 'Seatbelt Required';
  String get seatbeltRequiredBody => _es
      ? 'Asegúrate de que todos los pasajeros usen el cinturón.'
      : 'Ensure all passengers wear their seatbelt.';
  String get deliver5StarService =>
      _es ? 'Brinda servicio 5 estrellas' : 'Deliver 5-Star Service';
  String get makeRideMemorableSubtitle =>
      _es ? 'Haz cada viaje memorable' : 'Make every ride memorable';
  String get greetEveryRider =>
      _es ? 'Saluda a cada pasajero' : 'Greet Every Rider';
  String get greetEveryRiderBody => _es
      ? 'Dale la bienvenida a los pasajeros por su nombre.'
      : 'Welcome riders by name.';
  String get efficientRoutes => _es ? 'Rutas eficientes' : 'Efficient Routes';
  String get efficientRoutesBody => _es
      ? 'Sigue la navegación GPS y toma la ruta más rápida.'
      : 'Follow GPS navigation and take the fastest route.';
  String get respectPreferences =>
      _es ? 'Respeta las preferencias' : 'Respect Preferences';
  String get respectPreferencesBody => _es
      ? 'Mantén la música baja y pregunta las preferencias.'
      : 'Keep music low and ask for preferences.';
  String get goExtraMile => _es ? 'Da un esfuerzo extra' : 'Go the Extra Mile';
  String get goExtraMileBody => _es
      ? 'Ayuda con el equipaje y ofrece una experiencia premium.'
      : 'Help with luggage and offer a premium experience.';

  // ── Signup ──
  /// Headings that split the driver's document checklist in two.
  /// Shown when nine digits are in but they cannot be an SSN.
  String get ssnNotPossible => _es
      ? 'Ese número no puede ser un Social Security Number. Revisa los dígitos.'
      : 'That cannot be a Social Security Number. Check the digits.';
  String get docsAboutYou => _es ? 'Sobre ti' : 'About you';
  String get docsAboutYourCar => _es ? 'Sobre tu auto' : 'About your car';
  String get carRegistration =>
      _es ? 'Registro del vehículo' : 'Car Registration';
  String get carRegistrationSubtitle => _es
      ? 'Toma o sube una foto de tu registro'
      : 'Take or upload a photo of your registration';

  // ── Scheduled rides ──
  String get claimedLabel => _es ? 'Reclamado' : 'Claimed';
  String get contactSupportToCancel =>
      _es ? 'Contacta soporte para cancelar' : 'Contact Support to cancel';
  String labelCopied(String label) => _es ? '$label copiado' : '$label copied';
  String get locationServicesDisabled => _es
      ? 'Servicios de ubicación desactivados'
      : 'Location services disabled';
  String get locationPermissionDenied =>
      _es ? 'Permiso de ubicación denegado' : 'Location permission denied';

  // ── Remaining hardcoded strings ───────────────────────────────────────────
  String get call911Assistance => _es
      ? 'Llama al 911 para asistencia inmediata'
      : 'Call 911 for immediate assistance';
  String get call911OrEmergency => _es
      ? 'Llama al 911 o servicios de emergencia'
      : 'Call 911 or emergency services';
  String get noPhoneNumberAvailable => _es
      ? 'No hay numero de telefono disponible'
      : 'No phone number available';
  String get thenDirection => _es ? 'Luego' : 'Then';
  String get backgroundCheckInitiated => _es
      ? 'Verificacion de antecedentes iniciada! Revisa tu email.'
      : 'Background check initiated! Check your email.';
  String failedToUpload(String title, String error) =>
      _es ? 'Error al subir $title: $error' : 'Failed to upload $title: $error';
  String get failedToSendCode => _es
      ? 'Error al enviar codigo. Intenta de nuevo.'
      : 'Failed to send code. Try again.';
  String get pleaseEnterFullCode => _es
      ? 'Por favor ingresa el codigo completo.'
      : 'Please enter the full code.';
  String get failedToResendCode => _es
      ? 'Error al reenviar. Intenta de nuevo.'
      : 'Failed to resend. Try again.';
  String get serverUrlSaved =>
      _es ? 'URL del servidor guardada' : 'Server URL saved';
  String get failedToSendCodeLogin => _es
      ? 'Error al enviar codigo. Intenta de nuevo.'
      : 'Failed to send code. Please try again.';
  String codeResentTo(String email) =>
      _es ? 'Codigo reenviado a $email' : 'Code resent to $email';
  String get noNotificationsYet =>
      _es ? 'Aun no hay notificaciones.' : 'No notifications yet.';
  String get typeToSearchForAddress => _es
      ? 'Escribe para buscar una direccion'
      : 'Type to search for an address';
  String get noMessagesInConversation => _es
      ? 'No hay mensajes en esta conversacion'
      : 'No messages in this conversation';
  String get failedToExportData => _es
      ? 'Error al exportar datos. Intenta de nuevo.'
      : 'Failed to export data. Please try again.';
  String get tripDidntHappenAnswer => _es
      ? 'Si te cobraron por un viaje que nunca se realizo, nos disculpamos por la inconveniencia.\n\n'
          'Esto puede pasar por:\n'
          '- Un conductor inicio el viaje accidentalmente\n'
          '- Errores de GPS\n'
          '- Fallas de la app\n\n'
          'Contacta a soporte e investigaremos y emitiremos un reembolso completo si se confirma.'
      : 'If you were charged for a ride that never took place, we apologize for the inconvenience.\n\n'
          'This can happen due to:\n'
          '\u2022 A driver starting the trip accidentally\n'
          '\u2022 GPS errors\n'
          '\u2022 App glitches\n\n'
          'Please contact support and we\'ll investigate and issue a full refund if confirmed.';
  String get payoutsConnected => _es ? 'Pagos conectados' : 'Payouts Connected';
  String rideForName(String name) =>
      _es ? 'Viaje para $name' : 'Ride for $name';
  String get consentRequired => _es
      ? 'Acepta el consentimiento para continuar'
      : 'Please accept the consent to proceed';
  String errorWithMessage(String error) =>
      _es ? 'Error: $error' : 'Error: $error';
  String emergencyAlertSentTo(int count) => _es
      ? 'Alerta de emergencia enviada a $count contacto${count > 1 ? 's' : ''}'
      : 'Emergency alert sent to $count contact${count > 1 ? 's' : ''}';

  // ── Missing keys added for full localization ──────────────────────────────
  String get quickAccessTitle => _es ? 'Acceso Rápido' : 'Quick Access';
  String get favoritesLabel => _es ? 'Favoritos' : 'Favorites';
  String get noFavoritePlacesMessage =>
      _es ? 'No tienes lugares guardados aún' : 'No favorite places saved yet';
  String get changeLabel => _es ? 'Cambiar' : 'Change';
  String get amLabel => 'AM';
  String get pmLabel => 'PM';
  String get tripIdLabel => _es ? 'ID de Viaje' : 'Trip ID';
  String get riderLabel => _es ? 'Pasajero' : 'Rider';
  String get vipTierLabel => 'VIP';
  String get premiumTierLabel => 'PREMIUM';
  String get comfortTierLabel => 'COMFORT';
  String get pickupAddressLabel =>
      _es ? 'Dirección de recogida' : 'Pickup address';
  String get dropoffAddressLabel =>
      _es ? 'Dirección de destino' : 'Dropoff address';
  String get noNewRidesUntilComplete => _es
      ? 'No recibirás nuevos viajes hasta completar este viaje reservado'
      : 'You won\'t receive new rides until this scheduled ride is completed';
  String get scheduledRideLabel => _es ? 'VIAJE RESERVADO' : 'SCHEDULED RIDE';
  String get pickupInLabel => _es ? 'Recogida en' : 'Pickup in';
  String get forPickup => _es ? 'para recogida' : 'until pickup';
  String get startRideButton => _es ? 'INICIAR VIAJE' : 'START RIDE';
  String get availableInLabel => _es ? 'DISPONIBLE EN' : 'AVAILABLE IN';
  String scheduledAvailableCount(int n) => _es
      ? (n == 1 ? '1 viaje disponible' : '$n viajes disponibles')
      : (n == 1 ? '1 ride available' : '$n rides available');
  // The driver's own next reservation on the offline sheet (owner spec
  // 2026-10-31, Lyft's "$13.03 Reserved Lyft · Go online by 7:10 AM").
  String reservedRideTitle(String price) =>
      _es ? '$price Viaje reservado' : '$price Reserved ride';
  String goOnlineBy(String time) =>
      _es ? 'Conéctate antes de las $time' : 'Go online by $time';
  // The same reservation on the map before it starts (owner 2026-11-05,
  // Lyft's "Reserved Lyft · 5:55 PM"; tapped, the "Scheduled Ride" card).
  String get reservedCalloutTitle =>
      _es ? 'Cruise reservado' : 'Reserved Cruise';
  String get resMapCardTitle => _es ? 'Viaje reservado' : 'Scheduled Ride';

  // ── Heat zones: riders building a trip (owner 2026-11-05) ──
  String get heatZoneTitle => _es ? 'Zona con pasajeros' : 'Riders nearby';
  String get heatZoneNavigate =>
      _es ? 'Navegar a la zona' : 'Navigate to zone';
  String get heatZoneArrived =>
      _es ? 'Llegaste a la zona' : "You're in the zone";
  String get heatZoneEnd => _es ? 'Terminar' : 'End';
  String get heatZoneNearby => _es ? 'Zona cercana' : 'Nearby zone';

  // ── Rider's floating support bubble (owner 2026-11-07) ──
  // Never the message text (owner rule: a support notice only says "open
  // the chat").
  String get supportBubbleLabel => _es ? 'Chat de soporte' : 'Support chat';
  String supportBubbleUnread(int n) => _es
      ? (n == 1 ? '1 mensaje nuevo' : '$n mensajes nuevos')
      : (n == 1 ? '1 new message' : '$n new messages');
  String get supportBubblePreviewTitle =>
      _es ? 'Soporte te escribió' : 'Support wrote to you';
  String get supportBubblePreviewBody =>
      _es ? 'Toca para abrir el chat' : 'Tap to open the chat';
  String get supportBubbleDismiss =>
      _es ? 'Ocultar chat de soporte' : 'Hide support chat';

  // ── The driver's reservation, tapped (owner 2026-11-03) ──
  String resDetailWith(String name) => _es ? 'con $name' : 'with $name';
  String get resDetailToday => _es ? 'Hoy' : 'Today';
  String get resDetailTomorrow => _es ? 'Mañana' : 'Tomorrow';
  String resDetailDateAt(String date, String time) =>
      _es ? '$date a las $time' : '$date at $time';
  String get resDetailPlanTitle =>
      _es ? 'Planea llegar a tiempo' : 'Plan ahead to arrive on time';
  String get resDetailPlanSub => _es
      ? 'Si el pasajero se demora, la espera se suma a tu pago'
      : 'If the rider is late, the wait is added to your pay';
  String get resDetailRideDetails => _es ? 'Detalles del viaje' : 'Ride details';
  String get resDetailGoOnlineSub => _es
      ? 'Si no estás en línea 30 minutos antes, la reserva vuelve al tablero'
      : 'Not online 30 minutes before, and the reservation goes back to the board';
  String resDetailPickupAt(String time) =>
      _es ? 'Recogida a las $time' : 'Pickup at $time';
  String get resDetailMoreInfo => _es ? 'Más info' : 'More info';
  String get resDetailHowTo =>
      _es ? 'Cómo completar tu viaje' : 'How to complete your ride';
  String get resDetailCancelPolicy =>
      _es ? 'Política de cancelación' : 'Cancel policy';
  // Owner 2026-12-26: he can let it go inside the last hour too (it is
  // then no longer offered to him) — the old "up to 1 hour before" is gone.
  String get resDetailCancelPolicySub => _es
      ? 'Si no puedes ir, avisa con tiempo'
      : "If you can't go, say so early";
  String get resDetailFaq =>
      _es ? 'Preguntas frecuentes de reservas' : 'Scheduled rides FAQ';
  String get resDetailFaqSub =>
      _es ? 'Más sobre las reservas' : 'More about scheduled rides';
  String get resDetailCancelConfirm => _es
      ? '¿Seguro que quieres cancelar esta reserva?'
      : 'Are you sure you want to cancel this reservation?';
  String get resDetailCancelConfirmBody => _es
      ? 'El viaje vuelve al tablero para otro conductor.'
      : 'The ride goes back to the board for another driver.';
  String get resDetailKeep => _es ? 'Mantener' : 'Keep';
  String get resDetailCancelled =>
      _es ? 'Reserva cancelada' : 'Reservation cancelled';
  String get resDetailCancelTooLate => _es
      ? 'Esta reserva ya no se puede cancelar aquí. Escribe a Soporte.'
      : 'This reservation can no longer be cancelled here. Write to Support.';

  // ── Its "More info" pages (owner-approved drawing 2026-11-03) ──
  /// [day] is "hoy"/"mañana"/"viernes 7 de nov" (es) or "today"/... (en).
  String resSubLead(String day, String time) => _es
      ? 'Tu reserva: $day, recogida a las $time'
      : 'Your reservation: $day, pickup at $time';
  String resHowStep1Body(String remindAt) => _es
      ? 'Es 30 minutos antes de la recogida. Si a esa hora no estás en línea, '
          'la reserva vuelve al tablero y ya no se te ofrece. Si a las '
          '$remindAt sigues desconectado, te mandamos un aviso.'
      : "It's 30 minutes before pickup. If you're not online by then, the "
          'reservation goes back to the board and is no longer offered to '
          "you. If you're still offline at $remindAt, we send you a reminder.";
  String get resHowStep2Title =>
      _es ? 'Confirma tu viaje' : 'Confirm your ride';
  // "como Lyft" (owner 2026-12-10): the offer comes when it is his time to
  // leave — his drive to the pickup + 10 min, 15 to 90 min before (owner
  // 2026-12-26: always guided to arrive 10 minutes early).
  String get resHowStep2Label => _es ? 'Al salir' : 'Time to go';
  String get resHowStep2Body => _es
      ? 'Cuando te toca salir hacia la recogida te sale como oferta: lo que '
          'tardas en llegar más 10 minutos, entre 15 y 90 minutos antes, para '
          'que llegues 10 minutos antes. Acéptala y el viaje empieza: la app '
          'te lleva a la recogida. Si la rechazas o no contestas a tiempo, la '
          'reserva vuelve al tablero.'
      : 'When it is time to leave for the pickup it comes to you as an offer: '
          'your drive there plus 10 minutes, 15 to 90 minutes before, so you '
          'get there 10 minutes early. Accept it and the ride starts: the app '
          'takes you to the pickup. If you reject it or do not answer in time, '
          'the reservation goes back to the board.';
  String get resHowStep3Title => _es
      ? 'Recoge al pasajero y termina el viaje'
      : 'Pick up the rider and finish the ride';
  String get resHowStep3Body => _es
      ? 'Como cualquier otro viaje. Si el pasajero se demora, la espera se '
          'suma a tu pago.'
      : 'Like any other ride. If the rider is late, the wait is added to your '
          'pay.';
  String get resPolYouTitle => _es ? 'Si tú cancelas' : 'If you cancel';
  // Owner 2026-12-26: inside the last hour he can still let it go — it
  // then goes to another driver and is not offered to him again.
  String resPolYouBody(String cancelBy) => _es
      ? 'Con "Cancelar viaje", hasta que te toque salir. Hazlo con tiempo: '
          'después de las $cancelBy (la última hora) la reserva ya no se te '
          'vuelve a ofrecer. Cuando te toque salir te sale la oferta para '
          'confirmarla: rechazarla o no contestar también la cancela. El viaje '
          'vuelve al tablero para otro conductor y al pasajero le avisamos que '
          'buscamos otro.'
      : 'With "Cancel ride", until it is time to leave. Do it early: after '
          '$cancelBy (the last hour) the reservation is not offered to you '
          'again. When it is time to leave the confirm offer comes in: '
          'rejecting it or not answering cancels it too. The ride goes back to '
          'the board for another driver and we tell the rider we are finding '
          'another one.';
  String get resPolOfflineTitle =>
      _es ? 'Si no te conectas a tiempo' : "If you don't go online in time";
  String resPolOfflineBody(String goOnlineBy) => _es
      ? 'A las $goOnlineBy, si no estás en línea, la reserva vuelve al tablero '
          'sola y ya no se te ofrece.'
      : "At $goOnlineBy, if you're not online, the reservation goes back to "
          'the board on its own and is no longer offered to you.';
  String get resPolRiderTitle =>
      _es ? 'Si el pasajero cancela' : 'If the rider cancels';
  String get resPolRiderBody => _es
      ? 'Más de 1 hora antes: no paga nada. Ya confirmado el viaje, como uno '
          'normal: si cancela cuando llevas más de 2 minutos en camino paga '
          'lo que ya manejaste hacia la recogida (mínimo \$5) y te llega tu '
          'parte. En VIP, si ya lo esperas en la recogida, paga el 60 % del '
          'viaje. Te avisamos al momento.'
      : 'More than 1 hour before: they pay nothing. Once you confirmed, like '
          'any ride: if they cancel after you have been on the way more than 2 '
          'minutes they pay for what you already drove toward the pickup (\$5 '
          'minimum) and you get your share. On VIP, once you wait at the '
          'pickup, they pay 60% of the trip. We let you know right away.';
  String get resPolNoShowTitle =>
      _es ? 'Si el pasajero no sale' : "If the rider doesn't show";
  /// [slider] is the no-show slider's own label (navRiderNoShow).
  String resPolNoShowBody(String slider) => _es
      ? 'Después de 5 minutos esperando en la recogida (10 en VIP), desliza '
          '"$slider": se cobra lo que manejaste hasta la recogida (en VIP, el '
          '60 % del viaje) y te llega tu parte.'
      : 'After 5 minutes waiting at the pickup (10 on VIP), slide "$slider": '
          'what you drove to the pickup is charged (on VIP, 60% of the trip) '
          'and you get your share.';
  String get resFaqQ1 => _es
      ? '¿Qué pasa si no me conecto a tiempo?'
      : "What if I don't go online in time?";
  String get resFaqA1 => _es
      ? 'Si a la hora de "Conéctate antes de" no estás en línea, la reserva '
          'vuelve al tablero y otro conductor la puede tomar. Ya no se te '
          'ofrece. 15 minutos antes te mandamos un aviso si sigues '
          'desconectado.'
      : 'If you\'re not online by the "Go online by" time, the reservation '
          'goes back to the board and another driver can take it. It is no '
          "longer offered to you. 15 minutes before, we remind you if you're "
          'still offline.';
  String get resFaqQ2 => _es
      ? '¿Me llegan otros viajes antes de la reserva?'
      : 'Do I get other rides before the reservation?';
  String get resFaqA2 => _es
      ? 'Sí, hasta 30 minutos antes de la recogida. Cuando te toca salir te '
          'sale tu reserva para confirmarla.'
      : 'Yes, until 30 minutes before pickup. When it is time to leave your '
          'reservation comes in for you to confirm.';
  String get resFaqQ3 =>
      _es ? '¿Cuándo empieza el viaje?' : 'When does the ride start?';
  String get resFaqA3 => _es
      ? 'Cuando te toca salir hacia la recogida (lo que tardas en llegar más '
          '10 minutos, entre 15 y 90 minutos antes) te sale como oferta. Al '
          'aceptarla empieza y la app te lleva a la recogida. Si la rechazas o '
          'no contestas, vuelve al tablero. Tienes que estar en línea 30 '
          'minutos antes.'
      : 'When it is time to leave for the pickup (your drive there plus 10 '
          'minutes, 15 to 90 minutes before) it comes to you as an offer. '
          'Accepting it starts the ride and the app takes you to the pickup. '
          'If you reject it or do not answer, it goes back to the board. You '
          'have to be online 30 minutes before.';
  String get resFaqQ4 => _es ? '¿Me pagan la espera?' : 'Am I paid for waiting?';
  String get resFaqA4 => _es
      ? 'Sí. Si el pasajero se demora más de los minutos gratis, la espera se '
          'suma a tu pago.'
      : 'Yes. If the rider takes longer than the free minutes, the wait is '
          'added to your pay.';
  String get resFaqQ5 => _es
      ? '¿Qué pasa si el pasajero cancela?'
      : 'What if the rider cancels?';
  String get resFaqA5 => _es
      ? 'Más de 1 hora antes no paga nada. Ya confirmado, como cualquier viaje: '
          'si llevas más de 2 minutos en camino paga lo que ya manejaste hacia '
          'la recogida (mínimo \$5) y te llega tu parte. En VIP, si ya lo '
          'esperas en la recogida, paga el 60 % del viaje. Te avisamos al '
          'momento.'
      : 'More than 1 hour before, they pay nothing. Once confirmed, like any '
          'ride: if you have been on the way more than 2 minutes they pay for '
          'what you already drove toward the pickup (\$5 minimum) and you get '
          'your share. On VIP, once you wait at the pickup, they pay 60% of '
          'the trip. We let you know right away.';
  String get resFaqQ6 =>
      _es ? '¿Cómo cancelo una reserva?' : 'How do I cancel a reservation?';
  String get resFaqA6 => _es
      ? 'Con "Cancelar viaje" en la página de la reserva. Hazlo con tiempo: en '
          'la última hora antes de la recogida la reserva ya no se te vuelve a '
          'ofrecer. Cuando te toca salir, rechazar la oferta para confirmarla '
          'también la cancela.'
      : 'With "Cancel ride" on the reservation page. Do it early: in the last '
          'hour before pickup the reservation is not offered to you again. '
          'When it is time to leave, rejecting the confirm offer cancels it '
          'too.';
  String get resFaqSupport => _es ? 'Escribir a Soporte' : 'Write to Support';

  // ── The driver's reservations page (owner-approved drawing 2026-11-03) ──
  String get myResNote => _es
      ? 'Conéctate 30 minutos antes de cada recogida. Cuando te toque salir te '
          'llega la oferta para confirmarla.'
      : 'Go online 30 minutes before each pickup. When it is time to leave the '
          'offer to confirm it comes in.';
  String get myResCardTitle => _es ? 'Viaje reservado' : 'Reserved ride';
  String myResIn(String duration) =>
      _es ? 'en $duration' : 'in $duration';
  String get myResOnTheWay => _es ? 'EN CAMINO' : 'ON THE WAY';
  String get myResConfirmed =>
      _es ? 'Confirmado: ve a la recogida' : 'Confirmed: head to the pickup';
  String myResStops(int n) => _es
      ? (n == 1 ? 'El viaje tiene 1 parada' : 'El viaje tiene $n paradas')
      : (n == 1 ? 'The ride has 1 stop' : 'The ride has $n stops');
  String get myResDetails => _es ? 'Ver detalles' : 'View details';
  String get myResNavigate =>
      _es ? 'Navegar a la recogida' : 'Navigate to pickup';
  // ── Reservations map, Lyft-style (owner 2026-11-03) ──
  String get resvConfirmTitle =>
      _es ? '¿Reservar este viaje?' : 'Reserve this ride?';
  String resvConfirmBody(String when) => _es
      ? 'Te comprometes a recoger a este pasajero el $when.'
      : "You're committing to pick up this passenger on $when.";
  String get resvImportant =>
      _es ? 'Detalles importantes' : 'Important details';
  String resvGoOnlineBold(String time) =>
      _es ? 'Conéctate antes de las $time' : 'Go online by $time';
  String get resvGoOnlineRest => _es
      ? ' y cuando te toque salir te llega la oferta para confirmar el viaje.'
      : ' and when it is time to leave the offer to confirm the ride comes in.';
  String get resvMissed => _es
      ? 'Si no te conectas a tiempo o rechazas esa oferta, la reserva vuelve '
          'al tablero y ya no se te ofrece.'
      : 'If you are not online in time or reject that offer, the reservation '
          'goes back to the board and is not offered to you again.';
  String get resvCancelInfo => _es
      ? 'Si no puedes ir, cancélala con tiempo desde la página de la reserva: '
          'en la última hora ya no se te vuelve a ofrecer.'
      : "If you can't go, cancel it early from the reservation page: in the "
          'last hour it is not offered to you again.';
  String get resvReserve => _es ? 'Reservar' : 'Reserve';
  String get resvViewPolicy => _es ? 'Ver política' : 'View policy';
  String get myResEnd => _es
      ? 'Viste todos tus viajes reservados. Más sobre las reservas.'
      : "You've seen all your reserved rides. More about reservations.";

  // ── Vehicle page ──
  String get addVehicleAsk => _es
      ? 'Escríbele a soporte para agregar otro vehículo — hace falta revisar su registro y su seguro.'
      : 'Contact support to add another vehicle — its registration and insurance have to be reviewed.';
  String get seeDetails => _es ? 'Ver detalles' : 'See details';
  String get noVehicleOnFile =>
      _es ? 'Sin vehículo registrado' : 'No vehicle on file';
  String get availableRideTypes =>
      _es ? 'Tipos de viaje disponibles' : 'Available ride types';
  String get rideTypesSubject => _es
      ? 'Sujeto a la disponibilidad de tu zona.'
      : 'All ride types subject to availability in your region.';
  String get tierFromYourVehicle => _es
      ? 'Según el vehículo que tienes registrado'
      : 'From the vehicle on your account';
  String get manageCar => _es ? 'Gestionar vehículo' : 'Manage car';
  String get viewDocuments => _es ? 'Ver documentos' : 'View documents';
  String get removeVehicle => _es ? 'Quitar vehículo' : 'Remove vehicle';
  String get removeVehicleAsk => _es
      ? '¿Seguro? Perderías sus documentos y su categoría.'
      : 'Are you sure? Its documents and tier go with it.';
  String get removeVehicleContactSupport => _es
      ? 'Escríbele a soporte para quitar tu vehículo.'
      : 'Contact support to remove your vehicle.';

  String get scheduledRidesTitle =>
      _es ? 'Viajes Reservados' : 'Scheduled Rides';
  String get noScheduledTrips => _es
      ? 'No hay viajes reservados disponibles'
      : 'No scheduled rides available';
  String get scheduledTripsHint => _es
      ? 'Los viajes reservados por pasajeros aparecerán aquí'
      : 'Rides scheduled by riders will appear here';
  String get acceptRideButton => _es ? 'ACEPTAR VIAJE' : 'ACCEPT RIDE';
  String get availableLabel => _es ? 'Solicitudes' : 'Requests';
  String get myRidesLabel => _es ? 'Mis Reservas' : 'My Scheduled';
  String scheduledRidesAvailableLabel(int count) => _es
      ? '$count viaje${count == 1 ? '' : 's'} reservado${count == 1 ? '' : 's'} disponible${count == 1 ? '' : 's'}'
      : '$count scheduled ride${count == 1 ? '' : 's'} available near you';
  /// The gold chip over the driver's map that opens the reservations map.
  String scheduledRidesAvailableChip(int count) => count == 1
      ? (_es
          ? '1 viaje reservado disponible'
          : '1 scheduled ride available')
      : (_es
          ? '$count viajes reservados disponibles'
          : '$count scheduled rides available');
  String get scheduledRideConfirmed =>
      _es ? 'Viaje reservado confirmado' : 'Scheduled ride confirmed';
  String get scheduledRideTakenBody => _es
      ? 'Esta reserva ya fue asignada a otro conductor.'
      : 'This reservation was already assigned to another driver.';
  String get scheduledRideNoLongerAvailable => _es
      ? 'Este viaje ya no está disponible'
      : 'This ride is no longer available';
  String get noScheduledRidesAvailable => _es
      ? 'No hay viajes reservados disponibles'
      : 'No scheduled rides available';
  String get cancelRideTitle => _es ? 'Cancelar viaje' : 'Cancel ride';
  String get cancelRideBody => _es
      ? 'El viaje volverá al marketplace y otro conductor podrá tomarlo.'
      : 'The ride will return to the marketplace and another driver can take it.';

  // ── Scheduled rides map screen ──
  String get schedMapTitle => _es ? 'Viajes programados' : 'Scheduled rides';
  String schedMapYourRides(int count) =>
      _es ? 'Tus viajes ($count)' : 'Your rides ($count)';
  String get schedMapAirport => _es ? 'Aeropuerto' : 'Airport';
  String get schedMapDate => _es ? 'Fecha' : 'Date';
  String get schedMapDateToday => _es ? 'Hoy' : 'Today';
  String get schedMapDateTomorrow => _es ? 'Mañana' : 'Tomorrow';
  String get schedMapTime => _es ? 'Hora' : 'Time';
  String get schedMapTimeMorning => _es ? 'Mañana' : 'Morning';
  String get schedMapTimeAfternoon => _es ? 'Tarde' : 'Afternoon';
  String get schedMapTimeNight => _es ? 'Noche' : 'Night';
  // Always a number, 0 included (owner spec 2026-10-31: "0 Rides available").
  String schedMapRidesAvailable(int count) => _es
      ? (count == 1 ? '1 Viaje disponible' : '$count Viajes disponibles')
      : (count == 1 ? '1 Ride available' : '$count Rides available');
  String get schedMapMoveToSearch =>
      _es ? 'Mueve el mapa para buscar viajes' : 'Move map to search for rides';
  String get schedMapSearchArea =>
      _es ? 'Buscar en esta zona' : 'Search this area';
  String get schedMapDismiss => _es ? 'Descartar' : 'Dismiss';
  String get schedMapReserve => _es ? 'RESERVAR' : 'RESERVE';

  // ── Rider home redesign (permissions screen) ──
  String get permsTitle => _es ? 'Permisos' : 'Permissions';
  String get permsSubtitle => _es
      ? 'Cruise funciona mejor con esto activado.'
      : 'Cruise works best with these on.';
  String get permsLocation => _es ? 'Ubicación' : 'Location';
  String get permsLocationDesc => _es
      ? 'Para ubicarte en el mapa y encontrar conductores cerca.'
      : 'To place you on the map and find drivers nearby.';
  String get permsNotifications => _es ? 'Notificaciones' : 'Notifications';
  String get permsNotificationsDesc => _es
      ? 'Para avisarte cuando tu conductor llega y sobre tu viaje.'
      : 'To tell you when your driver arrives and about your trip.';
  String get permsEnabled => _es ? 'Activado' : 'Enabled';
  String get permsMissing => _es ? 'Falta' : 'Missing';

  // ── Schedule hub + datetime + policy + airline select (2026-08-22) ──
  String get scheduleHubTitle => _es ? 'Programar' : 'Schedule';
  String get scheduleHubHeadline =>
      _es ? 'Planifica. Viaja relajado.' : 'Plan ahead. Ride relaxed.';
  String get scheduleHubSubtext => _es
      ? "Vuelo temprano. Cena tarde. Esa reunión inaplazable... reserva con tiempo."
      : "Early flight. Late dinner. Can't-miss meeting... book ahead.";
  // scheduleARide reuses the existing key ('Programar un Viaje' /
  // 'Schedule a Ride') defined up in the schedule block — no duplicate.
  String get scheduleHubToolsTitle =>
      _es ? 'Herramientas inteligentes' : 'Smart planning tools';
  String get calendarCardTitle => _es ? 'Tus calendarios' : 'Your calendars';
  String get calendarCardSubtitle => _es
      ? 'Recibe recordatorios personalizados'
      : 'Get personalized reminders';
  String get calendarConnectButton => 'Apple Calendar';
  String get calendarConnectButtonAndroid => 'Google Calendar';
  String get calendarDeniedBody => _es
      ? 'Sin acceso al calendario. Actívalo en Ajustes para ver tus próximos eventos aquí.'
      : 'Calendar access is off. Enable it in Settings to see your upcoming events here.';
  String get calendarNoEvents => _es
      ? 'No hay eventos en los próximos 7 días.'
      : 'No events in the next 7 days.';
  String get calendarUntitledEvent =>
      _es ? 'Evento sin título' : 'Untitled event';
  String get calendarScheduleRide => _es ? 'Programar viaje' : 'Schedule ride';

  // ── "Your rides" — the rider's active reservations in the hub ──
  String get yourRidesTitle => _es ? 'Tus reservas' : 'Your reservations';
  String get findingDriverLabel =>
      _es ? 'Buscando conductor' : 'Finding driver';
  // ── The reservation card (Inicio + Programar) and its page, 2026-11-08 ──
  String get nextReservation => _es ? 'Próxima reserva' : 'Next reservation';
  String get yourReservation => _es ? 'Tu reserva' : 'Your reservation';
  String seeAllReservations(int n) => _es ? 'Ver las $n' : 'See all $n';
  String reservationInMinutes(int m) => _es ? 'En $m min' : 'In $m min';
  String get reservationConfirmed => _es ? 'Confirmado' : 'Confirmed';
  String get reservationDriverAssigned =>
      _es ? 'Conductor asignado' : 'Driver assigned';
  String get cancelReservation =>
      _es ? 'Cancelar reserva' : 'Cancel reservation';
  String get viewCancelPolicy => _es ? 'Ver política' : 'View policy';
  // A reservation under way (owner 2026-11-08, "hazlo como lyft"): the
  // pickup time, never "your wait starts".
  String reservationOnTheWay(String name) =>
      _es ? '$name va en camino' : '$name is on the way';
  String reservationDriverHere(String name) =>
      _es ? '$name llegó' : '$name is here';
  String get reservationInTrip => _es ? 'En viaje' : 'On your ride';
  String get liveOnTheWay => _es ? 'En camino' : 'On the way';
  String get liveArrived => _es ? 'Llegó' : 'Arrived';
  String get liveInTrip => _es ? 'En viaje' : 'In ride';
  String pickupAtClock(String clock) =>
      _es ? 'Recogida a las $clock' : 'Pickup at $clock';
  String get seeMap => _es ? 'Ver mapa' : 'See map';
  String get driverArrivedEarly =>
      _es ? 'Llegó temprano' : 'Arrived early';
  String riderPickupIsAt(String clock) =>
      _es ? 'Tu recogida es a las $clock' : 'Your pickup is at $clock';
  String get riderNoChargeBefore => _es
      ? 'Sal a esa hora. No se cobra nada por esperarte antes.'
      : "Head out then. Nothing is charged for waiting before that.";
  String get extraWaitFeeActive =>
      _es ? 'Cargo por espera activo' : 'Extra wait fee active';
  String cancelFreeUntil(String clock) => _es
      ? 'Cancela gratis hasta ${_laLas(clock)}'
      : 'Free to cancel until $clock';
  String get cancelFreeNow =>
      _es ? 'Cancelar ahora es gratis' : 'Cancelling now is free';
  String cancelFeeNow(String fee) =>
      _es ? 'Cancelar ahora cuesta \$$fee' : 'Cancelling now costs \$$fee';

  // ── A reservation's page, alive (owner 2026-12-11, drawing
  // https://claude.ai/artifact/V4tCR3LP9QgMZht1fg39p2) ──
  /// "la 1:13 PM" / "las 2:13 PM": in Spanish the article follows the hour.
  String _laLas(String clock) =>
      clock.startsWith('1:') ? 'la $clock' : 'las $clock';
  String get resvTimeLeft => _es ? 'Faltan' : 'Starts in';

  /// "2 d 4 h" / "14 h 20 min" / "58 min" — minutes rounded up, so the
  /// last minute reads "1 min", never "0 min".
  String resvCountdown(Duration left) {
    final total = (left.inSeconds / 60).ceil().clamp(1, 1 << 30);
    final d = total ~/ (60 * 24);
    final h = (total % (60 * 24)) ~/ 60;
    final m = total % 60;
    if (d > 0) return h > 0 ? '$d d $h h' : '$d d';
    if (h > 0) return m > 0 ? '$h h $m min' : '$h h';
    return '$m min';
  }

  String get resvSearchingSub => _es
      ? 'Te avisamos cuando alguien la tome'
      : "We'll let you know when a driver takes it";
  String get resvNoteSaved => _es ? 'Nota guardada' : 'Note saved';
  /// "lun 9 nov" / "Mon, Nov 9" — a reservation's date, short.
  String reservationDate(DateTime t) {
    const wdEs = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
    const wdEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const moEs = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago',
        'sep', 'oct', 'nov', 'dic'];
    const moEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
        'Sep', 'Oct', 'Nov', 'Dec'];
    return _es
        ? '${wdEs[t.weekday - 1]} ${t.day} ${moEs[t.month - 1]}'
        : '${wdEn[t.weekday - 1]}, ${moEn[t.month - 1]} ${t.day}';
  }
  /// "Hoy" / "Mañana", or null past tomorrow (calendar days, not 24 h).
  String? reservationRelDay(DateTime t, DateTime now) {
    final diff = DateTime.utc(t.year, t.month, t.day)
        .difference(DateTime.utc(now.year, now.month, now.day))
        .inDays;
    return diff == 0 ? schedToday : diff == 1 ? schedTomorrow : null;
  }
  String get rideCancelFreeNote =>
      _es ? 'Esta cancelación es gratis.' : 'This cancellation is free.';
  String rideCancelFeeNote(String fee) => _es
      ? 'Se cobrará una tarifa de cancelación de \$$fee.'
      : "You'll be charged a \$$fee cancellation fee.";
  String rideCancelledFee(String fee) =>
      _es ? 'Viaje cancelado · tarifa de \$$fee' : 'Ride canceled · \$$fee fee';

  String get schedDateTimeTitle =>
      _es ? 'Programar un viaje' : 'Schedule a ride';
  String get schedDepart => _es ? 'Salida' : 'Depart';
  String get schedArrive => _es ? 'Llegada' : 'Arrive';
  String schedEstimatedRideTime(int minutes) => _es
      ? 'Tiempo estimado del viaje: $minutes min'
      : 'Estimated ride time: $minutes min';
  String schedDropoffAt(String time) =>
      _es ? 'Llegada: $time' : 'Drop-off: $time';
  String schedPickupAt(String time) =>
      _es ? 'Recogida: $time' : 'Pickup: $time';
  /// Under the wheels: the earliest a reservation can be (40 min ahead).
  String schedEarliest(String time) => _es
      ? 'Lo más pronto: $time · 40 min de anticipación'
      : 'Earliest: $time · 40 min ahead';
  /// "Viaje reservado" page, right after booking a reservation.
  String get bookedTitle => _es ? 'Viaje reservado' : 'Ride booked';
  String get bookedSubtitle => _es
      ? 'Te avisaremos cuando un conductor\nacepte tu viaje'
      : "We'll let you know when a driver\naccepts your ride";
  String get bookedWaitingDriver =>
      _es ? 'Esperando conductor' : 'Waiting for a driver';
  /// "Llegada aprox." beside the reservation time on "Viaje reservado".
  String get bookedArrivalApprox =>
      _es ? 'Llegada aprox.' : 'Arrives approx.';
  String get bookedSeeReservations =>
      _es ? 'Ver mis reservas' : 'See my reservations';
  /// "martes 10 nov" / "Tuesday, Nov 10".
  String bookedDay(DateTime t) => bookedWhen(t).split(' · ').first;
  /// "5:30 AM".
  String bookedClock(DateTime t) => bookedWhen(t).split(' · ').last;
  /// "lunes 9 nov · 3:20 PM" / "Monday, Nov 9 · 3:20 PM".
  String bookedWhen(DateTime t) {
    const wdEs = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes',
        'sábado', 'domingo'];
    const wdEn = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday',
        'Saturday', 'Sunday'];
    const moEs = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago',
        'sep', 'oct', 'nov', 'dic'];
    const moEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
        'Sep', 'Oct', 'Nov', 'Dec'];
    final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final clock =
        '$h12:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    final day = _es
        ? '${wdEs[t.weekday - 1]} ${t.day} ${moEs[t.month - 1]}'
        : '${wdEn[t.weekday - 1]}, ${moEn[t.month - 1]} ${t.day}';
    return '$day · $clock';
  }
  String get schedRouteLoading =>
      _es ? 'Calculando el tiempo del viaje…' : 'Working out the ride time…';
  String get schedArriveNeedsRoute => _es
      ? 'Para elegir la hora de llegada, primero elige las direcciones'
      : 'Choose the addresses first to pick an arrival time';
  String schedMovedToEarliest(String time) => _es
      ? 'Ya pasó esa hora: lo más pronto ahora es $time'
      : 'That time has passed: the earliest now is $time';
  String get schedPriorityNote => _es
      ? 'Los viajes programados tienen emparejamiento prioritario. Te avisaremos cuando un conductor acepte tu viaje.'
      : "Scheduled rides get priority matching. You'll be notified when a driver accepts your ride.";
  String get schedCancelEditFree =>
      _es ? 'Cancela o edita gratis' : 'Cancel or edit for free';
  String get schedToday => _es ? 'Hoy' : 'Today';
  String get schedTomorrow => _es ? 'Mañana' : 'Tomorrow';

  String get cancelPolicyTitle =>
      _es ? 'Política de cancelación' : 'Cancellation policy';
  String get cancelPolicyIntro => _es
      ? 'Cancela tu viaje gratis hasta 1 hora antes de la recogida. Si cancelas dentro de esa hora con un conductor asignado, se cobra la tarifa de cancelación de abajo. Si tu conductor ya va en camino, se cobra como un viaje normal: gratis los primeros 2 minutos y después lo que ya manejó hacia ti (mínimo \$5; en VIP, el 60 % del viaje si ya te espera). La app te muestra el monto antes de confirmar. Si no se ha encontrado conductor, no se cobra nada.'
      : "Cancel your ride for free up to 1 hour before pickup. If you cancel within that hour with a driver assigned, the cancellation fee below applies. If your driver is already on the way, it's charged like any ride: free for the first 2 minutes, then what they already drove toward you (\$5 minimum; on VIP, 60% of the trip once they are waiting). The app shows you the amount before you confirm. If no driver has been found, nothing is charged.";
  String cancelPolicyFeeLine(int fee) => _es
      ? 'Tarifa de cancelación: \$$fee o el precio inicial, el menor.'
      : 'Cancellation Fee: \$$fee or your upfront price, whichever is lower.';

  String get airlineSelectTitle =>
      _es ? 'Selecciona tu aerolínea' : 'Select your airline';
  String get airlineSkip => _es ? 'Omitir' : 'Skip';
  String airlinePopularAt(String code) =>
      _es ? 'Aerolíneas populares en $code' : 'Popular airlines at $code';
  String get airlineSeeMore => _es ? 'Ver más aerolíneas' : 'See more airlines';
  String get airlineSearchHint => _es ? 'Buscar aerolínea' : 'Search airlines';
  String get airlineNoResults => _es ? 'Sin resultados' : 'No results';

  // ── Rider booking flow rebuild (2026-08-22): addresses page, Select
  // {tier}, pickup-pin page, note sheet ──
  String get addressTitleStart => _es ? 'Inicio' : 'Start';
  String get addressTitleDestination => _es ? 'Destino' : 'Destination';
  String get stopFieldLabel => _es ? 'Parada' : 'Stop';
  String get scheduleAheadChip =>
      _es ? 'Programar con tiempo' : 'Schedule ahead';
  /// The search page's "when" chip (owner pick B 2026-11-08): now…
  String get whenNowChip => _es ? 'Ahora' : 'Now';
  /// …or scheduled (gold).
  String get whenScheduledChip => _es ? 'Programado' : 'Scheduled';
  String get whenNowSub =>
      _es ? 'Un conductor sale ya' : 'A driver heads out now';
  String get whenLaterSub => _es ? 'Eliges día y hora' : 'Pick a day and time';
  String selectTierLabel(String tier) =>
      _es ? 'Seleccionar $tier' : 'Select $tier';

  String get setPickupTitle =>
      _es ? 'Ajusta tu punto de recogida' : 'Set your pickup location';
  String get setPickupSub => _es
      ? 'Arrastra el mapa o edita la dirección para fijar tu recogida'
      : 'Drag map or edit address to set your pickup';
  String get pickupLocationField =>
      _es ? 'Punto de recogida' : 'Pickup location';
  // addNoteForDriver reuses the existing key defined in the trip block —
  // the "+" affordance is the icon next to it, not the text.
  String get addNoteForDriverButton =>
      _es ? 'Agregar nota para el conductor' : 'Add note for driver';
  String get noteSheetTitle => _es
      ? 'Para una recogida sin fricción, agrega una nota.'
      : 'For a smooth pickup, add a note.';
  String get pickupNoteField => _es ? 'Nota de recogida' : 'Pickup note';
  /// A reservation's time, short: "Hoy 8:15 PM", "Mañana 5:30 AM",
  /// "mar 11/10 5:30 AM" (Tue 11/10 in English).
  String schedShortWhen(DateTime t, DateTime now) {
    final day = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    final diff = DateTime.utc(day.year, day.month, day.day)
        .difference(DateTime.utc(today.year, today.month, today.day))
        .inDays;
    const wdEs = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
    const wdEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final clock =
        '$h12:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    final label = diff == 0
        ? schedToday
        : diff == 1
            ? schedTomorrow
            : '${(_es ? wdEs : wdEn)[t.weekday - 1]} ${t.month}/${t.day}';
    return '$label $clock';
  }
  /// On the pickup page of a reservation, above the button.
  String reservationAt(String when) =>
      _es ? 'Reserva: $when' : 'Reservation: $when';
  String payWith(String method) =>
      _es ? 'Pagar con $method' : 'Pay with $method';
  String get recommendedPin => _es ? 'Recomendado' : 'Recommended';
  /// The pin at a building's door (owner 2026-12-10).
  String get entrancePin => _es ? 'Entrada' : 'Entrance';

  String get noteChipGateCode => _es ? 'Código de portón' : 'Gate code';
  String get noteChipWearing => _es ? 'Llevo puesto' : "I'm wearing";
  String get noteChipCorner =>
      _es ? 'Estoy en la esquina de' : "I'm at the corner of";
  String get noteChipInFront => _es ? 'Estoy frente a' : "I'm in front of";
  String get noteChipDoorNumber => _es ? 'Número de puerta' : 'Door number';
  String get noteChipPickingUp => _es ? 'Recogerás a' : "You'll be picking up";

  // ── Home fleet carousel ("More ways to ride", 2026-08-22) ──
  // Approved one-liners per tier — not the picker copy, do not merge them.
  String get fleetBlackDesc => _es
      ? '7 puestos y espacio para maletas — tipo Suburban'
      : 'Seats for 7 with room for bags — Suburban-style rides';
  String get fleetPremiumDesc => _es
      ? 'Cómodo y amplio, hasta 6 personas'
      : 'Comfortable, roomier rides for up to 6';
  String get fleetCompactDesc =>
      _es ? 'SUV compacta o sedán cómodo' : 'A compact SUV or a comfy sedan';
  String get fleetStandardDesc => _es
      ? 'Sedán de todos los días, al mejor precio'
      : 'Everyday sedan rides at our lowest price';
  String get fleetElectricProDesc => _es
      ? 'Eléctrico y silencioso, cero emisiones'
      : 'Electric and silent, zero emissions';
  String get continueArrow => _es ? 'Continuar →' : 'Continue →';
  // Exact texts from the Shopify widget's __vrSearchMsgs rotation
  // (snippets-ride-request-airport.liquid:286).
  String get searchStatusMsg1 => _es ? 'Casi listo...' : 'Almost there...';
  String get searchStatusMsg2 =>
      _es ? 'Buscando tu chofer...' : 'Looking for your driver...';
  String get searchStatusMsg3 =>
      _es ? 'Buscando choferes cercanos...' : 'Searching nearby drivers...';
  String get searchStatusMsg4 => _es
      ? 'Conectándote con un viaje premium...'
      : 'Matching you with a premium ride...';

  // ── Driver Trip Accept Screen — new localization keys ─────────────────────
  // ── In-app turn-by-turn navigation (DriverNavView) ──
  String get navFollowRoute => _es ? 'Sigue la ruta' : 'Follow the route';
  String get navThen => _es ? 'Luego' : 'Then';
  String get navSlideToPickUp =>
      _es ? 'Desliza para recoger' : 'Slide to pick up';
  String get navSlideToFinish =>
      _es ? 'Desliza para terminar' : 'Slide to finish ride';
  String navWaitFor(String time) => _es ? 'Espera $time' : 'Wait for $time';
  // The nav panel's title at the point (owner 2026-11-04, Lyft): first
  // "notified", then the reservation's time or the wait.
  String get navPassengerNotified =>
      _es ? 'Pasajero notificado' : 'Passenger notified';
  String navPickupScheduledFor(String time) =>
      _es ? 'Recogida reservada a las $time' : 'Pickup scheduled for $time';
  String get navOverview => _es ? 'Vista general' : 'Overview';
  String get navRecenter => _es ? 'Recentrar' : 'Recenter';
  String get navReportProblem =>
      _es ? 'Reportar un problema' : 'Report a problem';
  String get navEstimatedEarnings =>
      _es ? 'Ganancia estimada' : 'Estimated earnings';
  String navRiderLocationStale(int seconds) =>
      _es ? 'hace ${seconds}s' : '${seconds}s ago';
  String get navExit => _es ? 'Salir de navegación' : 'Exit navigation';
  String get navRerouting => _es ? 'Recalculando ruta…' : 'Rerouting…';
  String get navOfflineKeepRoute => _es
      ? 'Sin conexión — siguiendo la última ruta'
      : 'Offline — keeping the last route';
  String get navRetry => _es ? 'Reintentar' : 'Retry';
  String get navGpsUnavailableTitle => _es ? 'Sin señal GPS' : 'No GPS signal';
  String get navGpsUnavailableBody => _es
      ? 'Revisa el GPS o los permisos de ubicación para seguir navegando.'
      : 'Check GPS or location permissions to keep navigating.';
  String get navOpenSettings => _es ? 'Abrir ajustes' : 'Open settings';
  String get navArrivedPickup =>
      _es ? 'Llegaste al pickup' : "You've arrived at the pickup";
  String get navArrivedDropoff =>
      _es ? 'Llegaste al destino' : "You've arrived at the destination";
  String get navArrivedStop =>
      _es ? 'Llegaste a la parada' : "You've arrived at the stop";
  String get navEndRoute => _es ? 'Terminar ruta' : 'End Route';
  String get navIArrived => _es ? 'He llegado' : "I've arrived";
  String get navCruiseNav => _es ? 'Cruise Maps' : 'Cruise Maps';
  // ── Navigation panel redesign (owner design 2026-11-02) ──
  String get navTripOptions => _es ? 'Opciones del viaje' : 'Trip options';
  String get navCancelCurrentTrip =>
      _es ? 'Cancelar viaje actual' : 'Cancel current trip';
  String get navLastTrip => _es ? 'Último viaje' : 'Last trip';
  String get navOnline => 'Online';
  String get navOffline => 'Offline';
  String get navPlusTips => '+ Tips';
  String navPickUpName(String name) =>
      _es ? 'Recoger a $name' : 'Pick up $name';
  String navStopOf(String name) => _es ? 'Parada de $name' : "$name's stop";
  String navDropOffName(String name) =>
      _es ? 'Dejar a $name' : 'Drop off $name';
  String get navContact => _es ? 'Contactar' : 'Contact';
  String get navReceivingRides =>
      _es ? 'Recibiendo viajes' : 'Receiving rides';
  String get navNotReceivingRides =>
      _es ? 'Te has desconectado' : "You're offline";
  String get navTapToTurnOff => _es ? 'Toca para apagar' : 'Tap to turn off';
  String get navTapToTurnOn => _es ? 'Toca para encender' : 'Tap to turn on';
  String get navSwipeHintOptions => _es
      ? 'Desliza hacia arriba para ver las opciones del viaje'
      : 'Swipe up for trip options';
  String get navSwipeHintFull => _es
      ? 'Desliza hacia arriba para ver el viaje completo'
      : 'Swipe up to see the whole trip';
  String get navWaitOver => _es
      ? 'Puedes cancelar el viaje o seguir esperando'
      : 'You can cancel the ride or keep waiting';
  String get navRiderNoShow => _es ? 'Pasajero no llegó' : "Rider didn't show";
  String get navRiderNoReturn =>
      _es ? 'Pasajero no regresó' : "Rider didn't return";
  String get navSlideToCancelTrip =>
      _es ? 'Desliza para cancelar el viaje' : 'Slide to cancel the ride';
  String get navSlideToDropoff =>
      _es ? 'Desliza para ir al destino' : 'Slide to head to drop-off';
  String get navQueuedRideCanceled =>
      _es ? 'Viaje en cola cancelado' : 'Queued ride canceled';
  String get navRiderDays => _es ? 'Días' : 'Days';
  String get supportNewMessages => _es ? 'Mensajes nuevos' : 'New messages';
  // Why the trip ended — never how much (owner 2026-11-02).
  String get riderNoShowPickupMsg => _es
      ? 'Tu viaje fue cancelado porque no llegaste al punto de recogida.'
      : "Your trip was cancelled because you didn't reach the pickup.";
  String get riderNoShowStopMsg => _es
      ? 'Tu viaje fue cancelado porque no regresaste a la parada.'
      : "Your trip was cancelled because you didn't return to the stop.";
  String get riderStopWaiting => _es
      ? 'Tu conductor te espera en la parada'
      : 'Your driver is waiting at the stop';
  String get fetchingAddress =>
      _es ? 'Obteniendo dirección...' : 'Getting address...';
  String get passengerConfirmedOnboard => _es
      ? 'El pasajero ha confirmado que está en tu vehículo'
      : 'Passenger confirmed they are in your vehicle';
  String newMessagesFromRider(int count) => _es
      ? '$count nuevo${count > 1 ? "s" : ""} mensaje${count > 1 ? "s" : ""} del pasajero'
      : '$count new message${count > 1 ? "s" : ""} from rider';
  // Safety sheet
  String get reportSafetyIssueTip =>
      _es ? 'Reportar problema de seguridad' : 'Report Safety Issue';
  String get reportSafetyIssueSubtitle => _es
      ? 'Reportar una preocupación de seguridad sobre este viaje'
      : 'Report a safety concern about this trip';
  String get shareMyLocationTip =>
      _es ? 'Compartir mi ubicación' : 'Share My Location';
  String get shareMyLocationSubtitle => _es
      ? 'Compartir viaje con un contacto de confianza'
      : 'Share trip with a trusted contact';
  String get problemWithPickup => _es
      ? 'Problema con dirección de recogida'
      : 'Problem with pickup address';
  String get problemWithPickupSubtitle => _es
      ? 'La ubicación de recogida es incorrecta o poco clara'
      : 'The pickup location is incorrect or unclear';
  String get problemWithDropoff => _es
      ? 'Problema con dirección de destino'
      : 'Problem with dropoff address';
  String get problemWithDropoffSubtitle => _es
      ? 'La ubicación de destino es incorrecta o poco clara'
      : 'The dropoff location is incorrect or unclear';
  String get problemWithTrip =>
      _es ? 'Problema con el viaje' : 'Problem with trip';
  String get problemWithTripSubtitle =>
      _es ? 'Otro problema con este viaje' : 'Other issue with this trip';
  String get contactSupportTip => _es ? 'Contactar soporte' : 'Contact Support';
  String get contactSupportSubtitle =>
      _es ? 'Hablar con un agente de soporte' : 'Speak with a support agent';
  // Cancellation reasons
  List<String> get pickupCancelReasons => _es
      ? [
          'La dirección es incorrecta',
          'No puedo encontrar el lugar',
          'El rider no está en la ubicación',
          'Otra razón'
        ]
      : [
          'The address is incorrect',
          "I can't find the place",
          'Rider is not at the location',
          'Other reason'
        ];
  List<String> get dropoffCancelReasons => _es
      ? [
          'La dirección es incorrecta',
          'No puedo llegar a ese lugar',
          'El destino no existe',
          'Otra razón'
        ]
      : [
          'The address is incorrect',
          "I can't get to that place",
          'The destination does not exist',
          'Other reason'
        ];
  List<String> get tripCancelReasons => _es
      ? [
          'El rider no aparece',
          'El rider canceló de forma inapropiada',
          'Problema de seguridad',
          'El viaje fue modificado sin mi consentimiento',
          'Otra razón'
        ]
      : [
          'Rider did not show up',
          'Rider cancelled inappropriately',
          'Safety concern',
          'The trip was modified without my consent',
          'Other reason'
        ];
  // Tooltip strings
  String get arrivedButtonTooltip => _es
      ? 'El botón se activa cuando ya estés en la dirección de pickup'
      : 'Button activates when you are at the pickup address';
  String get finishButtonTooltip => _es
      ? 'El botón se activa cuando ya estés en la dirección de destino'
      : 'Button activates when you are at the destination address';
  // Start trip button
  String get startingLabel => _es ? 'Iniciando...' : 'Starting...';
  String get startTripLabel => _es ? 'Iniciar Viaje' : 'Start Trip';
  String get startRideLabel => _es ? 'Iniciar Viaje' : 'Start Ride';
  // Message / Call action buttons
  String get messageAction => _es ? 'Mensaje' : 'Message';
  String get callAction => _es ? 'Llamar' : 'Call';

  // ── Scheduled Rides status badge extras ──────────────────────────────────
  String get rideConfirmed => _es ? 'Viaje Confirmado' : 'Ride Confirmed';
  String get pendingDriver => _es ? 'Conductor Pendiente' : 'Pending Driver';
  String get upcoming => _es ? 'Próximo' : 'Upcoming';

  // ── Rider Confirm Pickup Screen ────────────────────────────────────────────
  String get rideAutoStartWarning => _es
      ? 'El viaje comenzará automáticamente\nsi olvidaste confirmar'
      : 'The ride will start automatically\nif you forgot to confirm';

  // ── Scheduled Rides Screen (rider) ────────────────────────────────────────
  String get driverAssignedLabel =>
      _es ? 'Conductor Asignado' : 'Driver Assigned';

  // ── Referral Screen (remaining) ───────────────────────────────────────────
  String get giveGetTitle =>
      _es ? 'Da \$10, Recibe \$10' : 'Give \$10, Get \$10';
  String get shareCodeBannerSubtitle => _es
      ? 'Comparte tu código con amigos. Cuando se unan,\nambos ganan \$10.'
      : 'Share your code with friends. When they join,\nyou both earn \$10.';
  String shareInviteMessage(String code) => _es
      ? '¡Únete a Cruise! Usa mi código de referido $code cuando te registres y obtén \$10 de descuento en tu primer viaje. ¡Descarga la app ahora! 🚗✨'
      : 'Join me on Cruise! Use my referral code $code when you sign up and get \$10 off your first ride. Download the app now! 🚗✨';
  String get shareInviteSubject => _es
      ? '¡Únete a Cruise — obtén \$10 de descuento!'
      : 'Join Cruise — get \$10 off!';
  String get haveAFriendsCode =>
      _es ? '¿Tienes el código de un amigo?' : "Have a Friend's Code?";
  String get enterCodeHint => _es ? 'INGRESA EL CÓDIGO' : 'ENTER CODE';

  // ── Account Screen (remaining) ────────────────────────────────────────────
  String get emailVerificationTitle =>
      _es ? 'Verificación de Email' : 'Email Verification';
  String get emailVerificationDesc => _es
      ? 'Enviaremos un código de verificación a tu dirección de email.'
      : "We'll send a verification code to your email address.";
  String get enterCodeSentToEmail => _es
      ? 'Ingresa el código enviado a tu email:'
      : 'Enter the code sent to your email:';
  String get verificationFailed => _es
      ? 'Verificación fallida. Intenta de nuevo.'
      : 'Verification failed. Try again.';
  String get verificationFailedName => _es
      ? 'No hemos podido verificar tu identidad. Ingresa una identificación que coincida con el nombre y apellido de tu cuenta.'
      : 'We could not verify your identity. Please provide an ID that matches the first and last name on your account.';
  String get placeLabel => _es ? 'Lugar' : 'Place';
  String addLabelFor(String label) => _es ? 'Agregar $label' : 'Add $label';
  String setLabelAddress(String label) =>
      _es ? 'Establecer dirección de $label' : 'Set $label address';

  // ── Schedule Picker Sheet (remaining) ─────────────────────────────────────
  String get selectTimeTitle => _es ? 'Seleccionar hora' : 'Select Time';
  String get pickPreferredTime =>
      _es ? 'Elige tu hora preferida' : 'Pick your preferred time';
  String get chooseDateForRide =>
      _es ? 'Elige una fecha para tu viaje' : 'Choose a date for your ride';
  String get airportTripLabel => _es ? 'Viaje al aeropuerto' : 'Airport trip';
  String get confirmAndBook => _es ? 'Confirmar y Reservar' : 'Confirm & Book';

  // ── Pickup/Dropoff Search Screen (locpicker) ─────────────────────────────
  String get dropPinAtExactSpot => _es
      ? 'Coloca un pin en tu punto exacto'
      : 'Drop a pin at your exact spot';
  String get savedPlaces => _es ? 'Lugares guardados' : 'Saved places';
  String get recentLabel => _es ? 'Recientes' : 'Recent';
  String get enterPickupAddress =>
      _es ? 'Ingresa la dirección de origen' : 'Enter pickup address';
  String get moveMapToSetDropoff => _es
      ? 'Mueve el mapa para elegir destino'
      : 'Move map to set dropoff location';
  String get moveMapToSetPickup => _es
      ? 'Mueve el mapa para elegir origen'
      : 'Move map to set pickup location';
  String get setYourDropoff => _es ? 'Define tu destino' : 'Set your drop-off';
  String get setYourPickup => _es ? 'Define tu origen' : 'Set your pickup';
  String get setYourStop => _es ? 'Define tu parada' : 'Set your stop';
  String get moveMapToSetStop => _es
      ? 'Mueve el mapa para elegir la parada'
      : 'Move map to set your stop';
  String get moveMapToPreferredStop => _es
      ? 'Mueve el mapa hasta el punto de tu parada.'
      : 'Move map to where you want to stop.';
  /// The ✕ that empties a search field.
  String get clearField => _es ? 'Borrar' : 'Clear';
  String get moveMapToPreferredDropoff => _es
      ? 'Mueve el mapa hasta tu punto preferido de destino.'
      : 'Move map to your preferred drop-off location.';
  String get moveMapToPreferredPickup => _es
      ? 'Mueve el mapa hasta tu punto preferido de origen.'
      : 'Move map to your preferred pickup location.';
  String get locationCaps => _es ? 'UBICACIÓN' : 'LOCATION';
  String get cardPaymentLabel =>
      _es ? 'Tarjeta Débito / Crédito' : 'Debit/Credit Card';
  String get testModeLabel => _es ? 'Modo de Prueba' : 'Test Mode';
  String get simulatePayment => _es ? 'Simular pago' : 'Simulate payment';

  // ── Login Screen ──────────────────────────────────────────────────────────
  String get googleSignInCancelled => _es
      ? 'Inicio de sesión con Google cancelado'
      : 'Google Sign In was cancelled';
  String get googleNoEmail => _es
      ? 'No se pudo obtener el email de Google. Intenta de nuevo.'
      : 'Could not get email from Google. Please try again.';
  String googleSignInError(String e) => _es
      ? 'Error de inicio de sesión con Google: $e'
      : 'Google Sign In error: $e';
  String get appleSignInCancelled => _es
      ? 'Inicio de sesión con Apple cancelado'
      : 'Apple Sign In was cancelled';
  String appleSignInError(String e) => _es
      ? 'Error de inicio de sesión con Apple: $e'
      : 'Apple Sign In error: $e';
  String get failedToSendVerificationCode => _es
      ? 'Error al enviar código de verificación. Intenta de nuevo.'
      : 'Failed to send verification code. Please try again.';
  String failedToSendVerificationCodeError(String e) => _es
      ? 'Error al enviar código de verificación: $e'
      : 'Failed to send verification code: $e';
  String providerCredentialsRejected(String provider) => _es
      ? 'Credenciales de $provider rechazadas. Intenta de nuevo.'
      : '$provider credentials rejected. Please try again.';
  String registrationFailedWith(String e) =>
      _es ? 'Registro fallido: $e' : 'Registration failed: $e';
  String get enterYourEmailTitle =>
      _es ? 'Ingresa tu Email' : 'Enter Your Email';
  String get appleEmailExplanation => _es
      ? 'Apple no compartió tu email esta vez. Ingresa el email vinculado a tu Apple ID.'
      : 'Apple did not share your email this time. Please enter the email address linked to your Apple ID.';
  String accountAlreadyRegistered(String method) => _es
      ? 'Ya existe una cuenta con este $method. ¿Deseas iniciar sesión?'
      : 'An account with this $method is already registered. Would you like to log in instead?';
  String get logInBtn => _es ? 'Iniciar Sesión' : 'Log In';
  String get createAccountTitle => _es ? 'Crear cuenta' : 'Create account';
  String get createAccountSubtitle => _es
      ? 'Ingresa tus datos para registrarte.'
      : 'Enter your details to sign up.';
  String get acceptTermsDocuments => _es
      ? 'He leído y acepto los Términos de Servicio y todos los documentos legales.'
      : 'I have read and accept the Terms of Service and all legal documents.';
  String get acceptPrivacyData => _es
      ? 'Acepto la Política de Privacidad y el tratamiento de mis datos personales.'
      : 'I accept the Privacy Policy and the processing of my personal data.';
  String get enterPhoneToSignUp => _es
      ? 'Ingresa tu número de teléfono para registrarte.'
      : 'Enter your phone number to sign up.';
  String get enterEmailToSignUp => _es
      ? 'Ingresa tu email para registrarte.'
      : 'Enter your email to sign up.';
  String get emailAddressHint => _es ? 'Dirección de email' : 'Email address';
  String get continueWithPhone =>
      _es ? 'Continuar con Teléfono' : 'Continue with Phone';
  String get continueWithEmail =>
      _es ? 'Continuar con Email' : 'Continue with Email';
  String get continueWithGoogle =>
      _es ? 'Continuar con Google' : 'Continue with Google';
  String get continueWithApple =>
      _es ? 'Continuar con Apple' : 'Continue with Apple';
  String get signInBtn => _es ? 'Iniciar sesión' : 'Sign in';
  String get byContinuingAgree => _es
      ? 'Al continuar, aceptas nuestros '
      : 'By continuing, you agree to our ';
  String get termsLink => _es ? 'Términos' : 'Terms';
  String get andConjunction => _es ? ' y ' : ' and ';
  String get privacyPolicyLink =>
      _es ? 'Política de Privacidad' : 'Privacy Policy';

  // ── Login Password Screen ─────────────────────────────────────────────────
  String get invalidCredentialsNoAccount => _es
      ? 'Credenciales inválidas. No se encontró cuenta con este email.'
      : 'Invalid credentials. No account found with this email.';
  String get googleSignInFailed => _es
      ? 'Inicio de sesión con Google falló. Intenta de nuevo.'
      : 'Google sign-in failed. Please try again.';
  String get appleSignInFailed => _es
      ? 'Inicio de sesión con Apple falló. Intenta de nuevo.'
      : 'Apple sign-in failed. Please try again.';
  String get couldNotSendVerificationEmail => _es
      ? 'No se pudo enviar el email de verificación. Intenta de nuevo.'
      : 'Could not send verification email. Please try again.';
  String get whereToSendCode => _es
      ? '¿Dónde enviaremos tu\ncódigo de verificación?'
      : 'Where should we send\nyour verification code?';
  String get textMessageSms =>
      _es ? 'Mensaje de texto (SMS)' : 'Text message (SMS)';
  String get noContactMethodAvailable => _es
      ? 'No hay método de contacto disponible'
      : 'No contact method available';
  String get deviceClockOutOfSync => _es
      ? 'Reloj del dispositivo desincronizado. Ve a Ajustes → Fecha y Hora y activa "Ajustar automáticamente".'
      : 'Device clock out of sync. Go to Settings → Date & Time and enable "Set Automatically".';
  String get invalidEmailPhoneOrPassword => _es
      ? 'El correo/teléfono o la contraseña que ingresaste son incorrectos'
      : 'The email/phone or password you entered is incorrect';
  String get accountNoLongerExists =>
      _es ? 'Esta cuenta ya no existe' : 'This account no longer exists';
  String get orLower => _es ? 'o' : 'or';
  String get signInWithGoogle =>
      _es ? 'Iniciar sesión con Google' : 'Sign in with Google';
  String get signInWithApple =>
      _es ? 'Iniciar sesión con Apple' : 'Sign in with Apple';

  // ── Trip Receipt Screen ───────────────────────────────────────────────────
  String receiptSentToEmail(String email) =>
      _es ? 'Recibo enviado a $email' : 'Receipt sent to $email';
  String completedOnDate(String date) =>
      _es ? 'Completado · $date' : 'Completed · $date';
  String get tripDetailsHeader => _es ? 'Detalles del Viaje' : 'Trip Details';
  String get fareBreakdownHeader => _es ? 'Resumen de Pago' : 'Payment Summary';
  String get baseFareLabel => _es ? 'Tarifa base' : 'Base fare';
  String mileageLabel(String dist) =>
      _es ? 'Distancia ($dist)' : 'Mileage ($dist)';
  String timeFareLabel(String time) => _es ? 'Tiempo ($time)' : 'Time ($time)';
  String surgeLabel(String mult) => _es ? 'Recargo ($mult)' : 'Surge ($mult)';
  String waitTimeLabel(String time) =>
      _es ? 'Tiempo de espera ($time)' : 'Wait time ($time)';
  String get routeHeader => _es ? 'Ruta' : 'Route';
  String get pickupTagLabel => _es ? 'RECOGIDA' : 'PICKUP';
  String get dropoffTagLabel => _es ? 'DESTINO' : 'DROP-OFF';
  String get shareBtn => _es ? 'Compartir' : 'Share';
  String get sentLabel => _es ? 'Enviado' : 'Sent';
  String get thankYouForRiding => _es
      ? 'Gracias por viajar con Cruise'
      : 'Thank you for riding with Cruise';
  String get paidByPassengerLabel =>
      _es ? 'Pagado por el pasajero' : 'Paid by passenger';
  String get subtotalLabel => 'Subtotal';
  String get scheduledFeeLabel =>
      _es ? 'Cargo por viaje programado' : 'Scheduled ride fee';
  String get meetGreetLabel => 'Meet & Greet';
  String get cancellationFeeLabel =>
      _es ? 'Cargo por cancelación' : 'Cancellation fee';
  String get floridaTaxLabel => _es ? 'Impuesto' : 'Tax';
  String get tripFareLabel => _es ? 'Tarifa del viaje' : 'Trip fare';
  String get noTipLabel => _es ? 'Sin propina' : 'No tip';

  // ── Emergency Dialog (driver) ─────────────────────────────────────────────
  String get emergencyHelpTitle =>
      _es ? '¿Necesitas ayuda de emergencia?' : 'Need emergency help?';

  // ── Cancel / Confirm Overlay (rider tracking) ────────────────────────────
  String get cancellingTrip =>
      _es ? 'Cancelando viaje...' : 'Cancelling trip...';
  String get findAnotherRide => _es ? 'Buscar otro ride' : 'Find another ride';

  // ── Rider Confirm Pickup Screen (additional) ─────────────────────────────
  String get tripConfirmedExclaim =>
      _es ? '¡Viaje confirmado!' : 'Trip confirmed!';
  String get yourDriverHasArrived =>
      _es ? 'Tu conductor ha llegado' : 'Your driver has arrived';
  String driverIsWaiting(String name) =>
      _es ? '$name está esperando' : '$name is waiting';
  String get pressWhenWithDriver => _es
      ? 'Presiona cuando\nestés con el driver'
      : 'Press when you\nare with the driver';
  String get isWaiting => _es ? 'está esperando' : 'is waiting';
  String get driverDetected => _es ? 'Driver detectado' : 'Driver detected';
  String get finding => _es ? 'BUSCANDO' : 'FINDING';
  String get found => _es ? 'ENCONTRADO' : 'FOUND';
  String get followArrowToDriver => _es
      ? 'Sigue la flecha para\nencontrar a tu driver'
      : 'Follow the arrow to\nfind your driver';
  String get freeWaitTime => _es ? 'Tiempo de espera gratis' : 'Free wait time';
  String get rideStartsAutomatically => _es
      ? 'El viaje comenzará automáticamente si olvidaste confirmar'
      : 'The ride will start automatically if you forgot to confirm';
  String get yourTripConfirmed =>
      _es ? 'Tu viaje\nconfirmado' : 'Your trip\nconfirmed';

  // ── Find-My pickup redesign (2026-09-12) ──
  String get toYourDriver => _es ? 'hasta tu conductor' : 'to your driver';
  /// The arrival page's chip before both fixes exist (owner 2026-12-11).
  String get locatingYou =>
      _es ? 'Buscando tu ubicación…' : 'Finding your location…';
  String riderWaitAfterFree(String fee) => _es
      ? 'Después se cobran \$$fee por minuto.'
      : 'After that, \$$fee per minute.';
  String riderExtraWaitRate(String fee) => _es
      ? 'Se cobran \$$fee por cada minuto extra.'
      : '\$$fee for each extra minute.';
  String get pickupCodeTitle => _es ? 'CÓDIGO DE RECOGIDA' : 'PICKUP CODE';
  String get pickupCodeTellDriver =>
      _es ? 'Díselo a tu conductor' : 'Tell it to your driver';
  /// The rider's trip sheet: the code at hand from the start.
  String get pickupCodeShort => _es ? 'Código' : 'Code';
  String get supportAction => _es ? 'Soporte' : 'Support';
  String get driverConfirmedStarting => _es
      ? 'Tu conductor confirmó · Empezando tu viaje…'
      : 'Your driver confirmed · Starting your ride…';

  // Driver side: the PIN card that unlocks Start Ride (2026-09-12).
  String get pickupCodeAskRider =>
      _es ? 'Pregúntale al pasajero' : 'Ask the rider';
  /// Nav panel (owner-approved drawing 2026-11-03): the locked slider while
  /// the code is not in yet, and the row once it is.
  String get navWaitingCode =>
      _es ? 'Esperando el código' : 'Waiting for the code';
  String get pickupCodeConfirmedShort =>
      _es ? 'Código confirmado' : 'Code confirmed';
  String get pickupCodeInvalid =>
      _es ? 'Código incorrecto — intenta de nuevo' : 'Invalid code — try again';
  String get pickupCodeTooManyAttempts => _es
      ? 'Demasiados intentos — intenta más tarde'
      : 'Too many attempts — try again later';
  /// The code did not reach the server (2026-12-12): shown inside the
  /// code card, never as a bar over the slider.
  String get pickupCodeNetwork => _es
      ? 'No se pudo verificar. Revisa tu conexión e inténtalo otra vez.'
      : "Couldn't verify the code. Check your connection and try again.";
  String get pickupCodeMatched => _es
      ? 'Código confirmado — ya puedes iniciar'
      : 'Code confirmed — you can start now';

  // ── Driver offer card badges (2026-04-11 stack-of-badges policy) ─
  // Each badge is a single short label that can stack with the others
  // in a Wrap. Used by driver_online_widgets._buildOfferBadge.
  // Examples shown on the offer card:
  //   immediate, card    →  (no badges)
  //   immediate, cash    →  [PAGO EN EFECTIVO]
  //   scheduled, card    →  [RESERVADO]
  //   scheduled, cash    →  [RESERVADO]  [EFECTIVO]
  //   scheduled, airport →  [RESERVADO]  [AEROPUERTO]
  //   scheduled, airport+cash → [RESERVADO]  [AEROPUERTO]  [EFECTIVO]
  String get badgeReserved => _es ? 'RESERVADO' : 'RESERVED';
  /// The reservation's own 1-hour confirm offer (owner 2026-11-03).
  String get badgeConfirmReservation =>
      _es ? 'CONFIRMA TU RESERVA' : 'CONFIRM YOUR RESERVATION';
  /// A driver early at a reservation's pickup (owner 2026-11-03, Lyft's
  /// "You're here early" / "Scheduled").
  String get earlyArrivalTitle =>
      _es ? 'Llegaste temprano' : "You're here early";
  String get earlyArrivalOk => _es ? 'Ok' : 'Okay';
  String earlyArrivalBody(String name, String time) => _es
      ? 'Le avisamos a $name que llegaste, por si ya está listo. Tu espera '
          'empieza a contar a las $time.'
      : "We let $name know you've arrived in case they're ready to go. Your "
          'wait starts counting at $time.';
  String get pickupBadgeReserved => _es ? 'Reservado' : 'Scheduled';
  String get resConfirmCancelledBanner => _es
      ? 'Cancelaste tu viaje reservado'
      : 'You cancelled your reserved ride';
  String get badgeAirport => _es ? 'AEROPUERTO' : 'AIRPORT';
  String get badgeCash => _es ? 'EFECTIVO' : 'CASH';
  // Used standalone on immediate cash trips (slightly longer label
  // because there are no other badges next to it).
  String get badgeCashRide => _es ? 'PAGO EN EFECTIVO' : 'CASH RIDE';

  // Driver toast when a trip is cancelled remotely (dispatch / auto).
  String get driverTripCancelledReturning => _es
      ? 'Viaje cancelado. Volviendo a las ofertas.'
      : 'Trip cancelled. Returning to ride requests.';

  // Driver notice when dispatch reassigned the trip to another driver
  // (POST /admin/trips/{id}/reassign) — the driver stays online.
  String get tripReassigned => _es ? 'Viaje reasignado' : 'Trip reassigned';
  String get driverTripReassignedReturning => _es
      ? 'Este viaje fue asignado a otro conductor. Sigues en línea.'
      : 'This trip was assigned to another driver. You are still online.';
  String get clockSkewTitle =>
      _es ? 'La hora de tu teléfono está mal' : 'Your phone clock is wrong';
  String get clockSkewBody => _es
      ? 'Activa la hora automática en Ajustes para seguir usando Cruise.'
      : 'Turn on automatic date & time in Settings to keep using Cruise.';
  String get maintenanceGoTitle =>
      _es ? 'Cruise está en mantenimiento' : 'Cruise is under maintenance';
  String get maintenanceGoBody => _es
      ? 'No se puede conectar por ahora. Te avisaremos cuando vuelva el servicio.'
      : 'You cannot go online right now. We will let you know when service is back.';
  String get maintenanceClaimBlocked => _es
      ? 'Cruise está en mantenimiento: no se pueden reservar viajes por ahora.'
      : 'Cruise is under maintenance: rides cannot be reserved right now.';
  // Dispatch online/offline switch (owner spec 2026-10-29).
  String get dispatchPresenceOffline =>
      _es ? 'Has sido desconectado' : 'You have been disconnected';
  String get dispatchPresenceOfflineBody =>
      _es ? 'No estás recibiendo viajes' : 'You are not receiving rides';
  String get dispatchPresenceOnline =>
      _es ? 'Estás conectado' : 'You are online';
  String get dispatchPresenceOnlineBody =>
      _es ? 'Disponible para recibir viajes' : 'Available to receive rides';
  String get rideTakenByAnotherDriver =>
      _es ? 'Otro conductor lo tomó' : 'Another driver took it';
  String get driverRideTakenReturning => _es
      ? 'Este viaje ya fue asignado a otro conductor. Sigues en línea.'
      : 'This ride was already assigned to another driver. You are still online.';

  // Rider gold-snackbar messages used by the auto-cancel flow.
  String get riderNoDriversFoundTryAgain => _es
      ? 'No encontramos un conductor disponible. Intenta de nuevo.'
      : "We couldn't find a driver in time. Please try again.";

  // Rider instant-cancel flow: the confirmation body lives in
  // cancelAfterAssignBody (near line 1190); success shows the cancel
  // overlay's tripCancelled string.

  // Driver scheduled-rides "Release this ride" strings.
  String get releaseRideButton =>
      _es ? 'Liberar este viaje' : 'Release this ride';
  String get releaseRideTitle =>
      _es ? '¿Liberar este viaje reservado?' : 'Release this scheduled ride?';
  String get releaseRideBody => _es
      ? 'El viaje volverá al marketplace para que otro conductor lo tome. Esto NO cancela el viaje del rider.'
      : 'The ride will go back to the marketplace so another driver can pick it up. This does not cancel the trip for the rider.';
  String get releaseRideKeep => _es ? 'Mantener' : 'Keep';
  String get releaseRideConfirm => _es ? 'Liberar' : 'Release';
  String get releaseRideOk => _es
      ? 'Viaje liberado. Ya está en el marketplace.'
      : 'Ride released. It is back in the marketplace.';
  String get releaseRideError => _es
      ? 'No se pudo liberar el viaje. Intenta de nuevo.'
      : 'Could not release the ride. Please try again.';

  // ── Scheduled-time format helpers (driver offer card + offers screen) ─
  // The "Hoy a las HH:MM (ahora)" / "Today at HH:MM (now)" labels live
  // here so the driver app shows them in the phone's language. Use
  // schedTimeNow / schedTimeInMinutes / schedTimeInHours / schedTimeFutureDay
  // by passing the already-12-hour-formatted time string and the deltas.
  String schedTimeNow(String timeStr) =>
      _es ? 'Hoy a las $timeStr (ahora)' : 'Today at $timeStr (now)';
  String schedTimeInMinutes(String timeStr, int minutes) => _es
      ? 'Hoy a las $timeStr (en $minutes min)'
      : 'Today at $timeStr (in $minutes min)';
  String schedTimeInHours(String timeStr, int hours, int extraMinutes) => _es
      ? 'Hoy a las $timeStr (en ${hours}h ${extraMinutes}m)'
      : 'Today at $timeStr (in ${hours}h ${extraMinutes}m)';
  String schedTimeFutureDay(int day, int monthIndex0, String timeStr) {
    const monthsEs = [
      'Ene',
      'Feb',
      'Mar',
      'Abr',
      'May',
      'Jun',
      'Jul',
      'Ago',
      'Sep',
      'Oct',
      'Nov',
      'Dic',
    ];
    const monthsEn = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final m = (_es ? monthsEs : monthsEn)[monthIndex0];
    return _es ? '$day $m a las $timeStr' : '$m $day at $timeStr';
  }

  // Driver offer card — rider quality labels.
  String get newRiderLabel => _es ? 'Nuevo pasajero' : 'New rider';

  String get findingYouAnotherDriver =>
      _es ? 'Buscando otro conductor…' : 'Finding you another driver…';
  String get yourPickupIsUnchanged => _es
      ? 'Tu punto de recogida no cambia.'
      : 'Your pickup spot has not changed.';

  // Rider tracking — the assigned driver handed the trip back to dispatch.
  String get lookingForAnotherDriver => _es
      ? 'Tu conductor no pudo tomar el viaje. Buscando otro para ti…'
      : 'Your driver could not take the trip. Finding you another one…';

  // Support chat — label above the quick-reply topic pills.
  String get chooseATopic => _es ? 'ELIGE UN TEMA' : 'CHOOSE A TOPIC';

  // Rider tracking — support menu on the driver card.
  String get call911 => _es ? 'Llamar al 911' : 'Call 911';
  String get changeDestination =>
      _es ? 'Cambiar destino' : 'Change destination';
  String get changeDestinationViaSupport => _es
      ? 'Soporte cambiará tu destino y avisará al conductor.'
      : 'Support will change your destination and tell the driver.';
  String get trackMyCruiseRideLive =>
      _es ? 'Sigue mi viaje de Cruise en vivo:' : 'Track my Cruise ride live:';

  // Driver trip screen — header menu subtitles.
  String get backToDriverHomeSubtitle =>
      _es ? 'Volver a la pantalla principal' : 'Back to the main screen';
  String get driverMenuSubtitle =>
      _es ? 'Perfil, nivel y ajustes' : 'Profile, level and settings';
  String get earningsMenuSubtitle =>
      _es ? 'Ver tus ganancias del día' : 'See today\'s earnings';
  String get helpMenuSubtitle =>
      _es ? 'Problemas con el viaje o soporte' : 'Trip problems or support';

  // Driver "trip accepted" celebration overlay.
  String get tripAcceptedTitle => _es ? 'Viaje Aceptado' : 'Trip Accepted';
  String riderIsWaiting(String firstName) =>
      _es ? '$firstName está esperando' : '$firstName is waiting';

  // Shown when the driver app could not take the trip it had just been
  // assigned, so the trip was handed back to dispatch for another driver.
  String get tripReturnedToDispatch => _es
      ? 'No pudimos abrir el viaje. Quedó libre para otro conductor.'
      : "We couldn't open the trip. It was released to another driver.";

  // Generic fallback labels used by offer cards when the trip payload
  // is missing addresses or names. These are visible in the offer
  // notifications, so they need to be localised.
  String get pickupFallback => _es ? 'Recogida' : 'Pickup';
  String get dropoffFallback => _es ? 'Destino' : 'Drop-off';
  String get riderFallback => _es ? 'Rider' : 'Rider';

  // Trip-share error snackbar with the underlying error appended.
  String couldNotShareTripError(String error) => _es
      ? 'No se pudo compartir el viaje: $error'
      : 'Could not share trip: $error';

  // notLoggedIn / navigateToPickup already defined further up in the
  // scheduled-trips strings block (around line 1362). Do not redeclare.

  // Cancel-failure snackbars from the rider waiting/tracking flow.
  String get cancelTripCheckConnection => _es
      ? 'No se pudo cancelar — revisa tu conexión.'
      : 'Could not cancel — check your connection.';
  String get cancelOnServerFailedActive => _es
      ? 'No se pudo cancelar en el servidor — el viaje puede seguir activo.'
      : 'Could not cancel on server — trip may still be active.';
  String get cancelRequestRetryBackground => _es
      ? 'La solicitud de cancelación puede no haber llegado al servidor — reintentaremos en segundo plano.'
      : 'Cancel request may not have reached the server — we will retry in the background.';

  // ── Driver pre-pickup cancel (accepted trip, before rider boards) ──────
  // Reason labels shown in the cancel bottom sheet; the machine strings
  // sent to the API live in driver_trip_accept_screen.dart.
  String get driverCancelReasonTitle =>
      _es ? '¿Por qué cancelas el viaje?' : 'Why are you cancelling?';
  String get driverCancelReasonVehicleIssue =>
      _es ? 'Problema con el vehículo' : 'Vehicle issue';
  String get driverCancelReasonRiderUnreachable =>
      _es ? 'No puedo contactar al pasajero' : 'Rider unreachable';
  String get driverCancelReasonSafety =>
      _es ? 'Preocupación de seguridad' : 'Safety concern';
  String get driverCancelReasonWrongPickup =>
      _es ? 'Ubicación de recogida incorrecta' : 'Wrong pickup location';
  String get driverCancelChooseTitle =>
      _es ? 'Elige el motivo para cancelar' : 'Choose a reason to cancel';
  String get driverCancelNoPay => _es
      ? 'No se te pagará por este viaje.'
      : 'You will not be paid for this trip.';
  String get driverCancelReasonNotDesirable =>
      _es ? 'El viaje no es deseable' : 'Trip not desirable';
  String get driverCancelReasonBadRoute =>
      _es ? 'Malas condiciones de la ruta' : 'Poor route conditions';
  String get driverCancelReasonDifficultPickup =>
      _es ? 'Punto de partida difícil' : 'Difficult pickup point';
  String get driverCancelReasonByAccident =>
      _es ? 'Viaje aceptado por accidente' : 'Trip accepted by accident';
  String get driverCancelReasonDestChanged =>
      _es ? 'Cambio en el destino' : 'Destination changed';
  String get driverCancelReasonPersonal =>
      _es ? 'Problema personal' : 'Personal issue';
  String get nextLabel => _es ? 'Siguiente' : 'Next';
  // Owner 2026-11-02: "debe decir are you sure you quieres cancelar el viaje?"
  String get driverCancelConfirmTitle => _es
      ? '¿Seguro que quieres cancelar el viaje?'
      : 'Are you sure you want to cancel the trip?';
  String get driverCancelConfirmBody => _es
      ? 'El viaje volverá al marketplace y se buscará otro conductor para el pasajero.'
      : 'The trip will return to the marketplace and another driver will be matched for the rider.';

  // ── Rider trip page redesign (owner 2026-11-03, drawing J6zTb8hfeKDqfFbzpx5jXb) ──
  String get trackDriverArrivesIn =>
      _es ? 'Tu conductor llega en' : 'Your driver arrives in';
  String get trackArrivesAt => _es ? 'Llega a las' : 'Arrives at';
  String get trackYouArriveIn =>
      _es ? 'Llegas a tu destino en' : 'You arrive in';
  String get trackYouArriveAt => _es ? 'Llegas a las' : 'Arrive at';
  String get trackDriverArrived =>
      _es ? 'Tu conductor llegó' : 'Your driver has arrived';
  String get trackDriverAlmostThere =>
      _es ? 'Tu conductor está llegando' : 'Your driver is almost there';
  String trackMinutes(int n) => '$n min';
  String get trackMeetAtPickup => _es
      ? 'Encuéntrate con tu conductor en el punto de recogida'
      : 'Meet your driver at the pickup spot';
  String get trackDriverWaiting =>
      _es ? 'Tu conductor te está esperando' : 'Your driver is waiting for you';
  /// "Te recoge en Crunch Fitness" — the sheet's status line, short enough
  /// for the pickup code beside it (owner 2026-12-11).
  String trackPicksUpAt(String place) =>
      _es ? 'Te recoge en $place' : 'Picks you up at $place';
  String trackWaitsAt(String place) =>
      _es ? 'Te espera en $place' : 'Waiting at $place';
  String get trackOnTheWay =>
      _es ? 'Vas camino a tu destino' : 'On your way to your destination';
  String get trackYourTrip => _es ? 'Tu viaje' : 'Your trip';
  String get trackYourDriver => _es ? 'Tu conductor' : 'Your driver';
  String get trackPickup => _es ? 'Recogida' : 'Pickup';
  String get trackStop => _es ? 'Parada' : 'Stop';
  String get trackDestination => _es ? 'Destino' : 'Destination';
  String get trackMessage => _es ? 'Mensaje' : 'Message';
  String get trackCall => _es ? 'Llamar' : 'Call';
  String get trackShare => _es ? 'Compartir' : 'Share';
  String get trackSupport => _es ? 'Soporte' : 'Support';
  String get trackContact => _es ? 'Contactar' : 'Contact';
  // Owner 2026-11-03: "debe decir receipt" — the same word in both languages.
  String get trackReceipt => 'Receipt';
  String get trackSwipeHint => _es
      ? 'Desliza hacia arriba para ver los detalles de tu viaje'
      : 'Swipe up to see your trip details';
  String get trackFullRoute => _es ? 'Ruta completa' : 'Full route';
  String get trackFollow => _es ? 'Seguir' : 'Follow';
  String get receiptSubtotal => 'Subtotal';
  String get receiptTaxes => _es ? 'Impuestos' : 'Taxes';
  String get receiptTotal => 'Total';
  String receiptPaidWith(String method) =>
      _es ? 'Pagado con $method' : 'Paid with $method';
  String get receiptUnavailable => _es
      ? 'No se pudo cargar el receipt. Intenta de nuevo.'
      : 'Could not load the receipt. Try again.';
  String get driverCancelConfirmButton =>
      _es ? 'Sí, cancelar viaje' : 'Yes, cancel trip';
  String get driverCancellingLabel => _es ? 'Cancelando...' : 'Cancelling...';
  String get driverCancelRiderAboard => _es
      ? 'El pasajero ya está a bordo — usa el flujo de finalizar viaje.'
      : 'The rider is already aboard — use the end-ride flow instead.';
  String get driverCancelFailed =>
      _es ? 'No se pudo cancelar el viaje' : 'Could not cancel the trip';

  // ── Rider cancel reasons (shared reference sheet, 2026-09-23) ──────
  // Labels for the rider's reason list; the machine strings sent to the
  // API live in lib/widgets/cancel_reason_sheet.dart (riderCancelReasons).
  String get riderCancelReasonNotNeeded =>
      _es ? 'Ya no necesito el viaje' : 'I no longer need the ride';
  String get riderCancelReasonWaitLong =>
      _es ? 'El tiempo de espera es muy largo' : 'The wait is too long';
  String get riderCancelReasonWrongDropoff =>
      _es ? 'Destino incorrecto' : 'Wrong destination';
  String get riderCancelReasonByAccident =>
      _es ? 'Pedí el viaje por accidente' : 'I booked by accident';
  String get riderCancelReasonPrice =>
      _es ? 'Problema con el precio' : 'Price issue';
  String get riderCancelFreeNote => _es
      ? 'Puedes cancelar gratis mientras buscamos tu conductor.'
      : 'You can cancel for free while we find your driver.';
  String get riderCancelInTripNote => _es
      ? 'Tu viaje está en curso — cancelar cobra el estimado completo.'
      : 'Your trip is underway — cancelling charges the full estimate.';
  String get riderCancelInTripBody => _es
      ? 'El viaje ya está en curso. Si cancelas ahora, se cobrará el estimado completo del viaje y tu conductor será pagado.'
      : 'The trip is already underway. If you cancel now, the full trip estimate will be charged and your driver will be paid.';

  // ── Cancel-code → user-friendly localized message ──────────────
  // Used by the rider UI to translate the canonical `cancelCode`
  // field on RiderTripState into a phrase the rider can read in
  // their phone language. Falls back to the raw `rawReason` (or a
  // generic message) when the code isn't recognised.
  //
  // Codes are intentionally string literals so this stays
  // independent of the rider_trip_controller import.
  String cancelCodeMessage(String? code, {String? rawReason}) {
    switch (code) {
      case 'auto:no_driver_found_10min':
        return _es
            ? 'No encontramos un conductor disponible. Intenta de nuevo.'
            : "We couldn't find a driver in time. Please try again.";
      case 'auto:scheduled_no_driver_30min':
        return _es
            ? 'No hubo conductor para tu viaje reservado. Reserva nuevamente.'
            : 'No driver was available for your scheduled ride. Please book again.';
      case 'auto:guardian_ghost_stale':
        return _es
            ? 'Tu viaje fue detenido por el sistema. Contacta a soporte.'
            : 'Your trip was stopped by the system. Please contact support.';
      case 'client:no_internet':
        return _es
            ? 'Sin conexión a internet. Revisa tu red e intenta de nuevo.'
            : 'No internet connection. Check your network and try again.';
      case 'client:no_session':
        return _es
            ? 'No pudimos verificar tu sesión. Intenta de nuevo.'
            : 'Could not verify your session. Please try again.';
      case 'client:create_failed':
        return _es
            ? 'No se pudo crear el viaje. Intenta de nuevo.'
            : 'Could not create the trip. Please try again.';
      case 'client:connection_error':
        return _es
            ? 'Error de conexión. Revisa tu red e intenta de nuevo.'
            : 'Connection error. Check your network and try again.';
      case 'client:payment_declined':
        return _es
            ? 'Tu pago fue rechazado. Revisa tu método de pago e intenta de nuevo.'
            : 'Your payment was declined. Check your payment method and try again.';
      case 'client:quote_refresh_required':
        return quoteRefreshRequired;
      default:
        if (rawReason != null && rawReason.isNotEmpty) return rawReason;
        return _es ? 'Tu viaje fue cancelado.' : 'Your trip was cancelled.';
    }
  }

  // ── Driver onboarding — Fase 2 (to-do hub estilo Lyft) ───────────
  String get obTodoTitle => _es ? 'Pendientes' : 'To-do';
  String obTodoCount(int n) => _es ? '$n pendientes' : '$n items';
  String get obItemPlateTitle =>
      _es ? 'Número de placa' : 'License plate number';
  String get obItemPlateSub => _es
      ? 'Esto ayudará a los pasajeros a confirmar el viaje correcto'
      : 'This will help passengers confirm the right ride';
  String get obItemSsnTitle =>
      _es ? 'Número de Seguro Social' : 'Social Security number';
  String get obItemSsnSub => _es
      ? 'Lo necesitamos para tu verificación de antecedentes'
      : 'We need it to run your background check';
  String get obItemLicenseTitle =>
      _es ? 'Licencia de conducir' : "Driver's License";
  String get obItemLicenseSub =>
      _es ? 'Confirma tu identidad' : 'Confirm your identity';
  String get obItemPhotoTitle => _es ? 'Foto de perfil' : 'Profile photo';
  String get obItemPhotoSub => _es
      ? 'Facilita que los pasajeros te encuentren'
      : 'Make it easy for riders to find you';
  String get obItemBackgroundTitle => _es
      ? 'Consentimiento de verificación de antecedentes'
      : 'Background check consent';
  String get obItemBackgroundSub =>
      _es ? 'Necesitamos tu autorización' : 'Your authorization is needed';
  String get obItemVehicleTitle => _es ? 'Vehículo' : 'Vehicle';
  String get obItemVehicleSub => _es
      ? 'Tengo un vehículo — 2018 o más nuevo, 4 puertas, 5 cinturones'
      : 'I have a vehicle — 2018 or newer, 4 doors, 5 seatbelts';
  String get obInReview => _es ? 'En revisión' : 'In review';
  // Shown next to the "In review" pill so a new driver knows the wait up
  // front instead of wondering when the account gets reviewed.
  String get obReviewEta => _es
      ? 'La revisión suele tardar de 24 a 72 horas'
      : 'Review usually takes 24 to 72 hours';
  // All onboarding items submitted (2026-08-25): the hub swaps the featured
  // "up next" card for the car hero + this copy while dispatch reviews.
  String get obAllInReviewTitle => _es ? '¡Todo listo!' : 'All set!';
  String get obAllInReviewSub => _es
      ? 'Estamos revisando tus documentos. Esta pantalla se actualiza sola en cuanto seas aprobado.'
      : "We're reviewing your documents. This screen updates on its own the moment you're approved.";
  String get obApprovedStatus => _es ? 'Aprobado' : 'Approved';
  String get obRejectedStatus => _es ? 'Rechazado' : 'Rejected';
  String obCompletedSection(int n) =>
      _es ? 'Completados ($n)' : 'Completed ($n)';
  String get obHereForYou => _es
      ? 'Sea lo que sea, estamos aquí para ti'
      : "Whatever it is, we're here for you";
  String get obContactUs => _es ? 'Contáctanos' : 'Contact us';
  String get obHelpCenter => _es ? 'Centro de ayuda' : 'Help Center';
  String get obResubmit => _es ? 'Reenviar' : 'Resubmit';
  String get obSkipForNow => _es ? 'Omitir por ahora' : 'Skip for now';
  String get obSubmittedReadOnly => _es
      ? 'Tu información fue enviada y está en revisión.'
      : 'Your information was submitted and is under review.';
  String get obDocApprovedReadOnly => _es
      ? 'Este documento está aprobado y vigente.'
      : 'This document is approved and current.';

  // ── Document items (registration / insurance / inspection) ───────
  String get obItemRegistrationTitle =>
      _es ? 'Registro del vehículo' : 'Vehicle registration';
  String get obItemRegistrationSub => _es
      ? 'Mantenlo vigente y a nombre de tu vehículo'
      : 'Keep it current and matching your vehicle';
  String get obItemInsuranceTitle => _es ? 'Seguro del auto' : 'Car insurance';
  String get obItemInsuranceSub => _es
      ? 'Tu nombre debe aparecer en la póliza'
      : 'Your name must be listed on the policy';
  String get obItemInspectionTitle =>
      _es ? 'Inspección del vehículo' : 'Vehicle inspection';
  String get obItemInspectionSub => _es
      ? 'Requerida para conductores de Alabama'
      : 'Required for Alabama drivers';

  // ── Digital contracts (e-acceptance, 2026-10-21) ──
  String get obItemContractsTitle =>
      _es ? 'Contratos legales' : 'Legal contracts';
  String get obItemContractsSub => _es
      ? 'Lee y firma los acuerdos del conductor'
      : 'Read and sign the driver agreements';
  String get contractsTitle => _es ? 'Contratos legales' : 'Legal contracts';
  String get contractsSubtitle => _es
      ? 'Lee y firma cada documento para poder conducir'
      : 'Read and sign each document to start driving';
  String get contractVersion => _es ? 'Versión' : 'Version';
  String get contractSignedChip => _es ? 'Firmado' : 'Signed';
  String get contractPendingChip => _es ? 'Pendiente' : 'Pending';
  String get contractReadAndAccept => _es
      ? 'He leído y acepto este documento'
      : 'I have read and accept this document';
  String get contractAcceptSign => _es
      ? 'Aceptar y firmar electrónicamente'
      : 'Accept and sign electronically';
  String get contractDownloadPdf =>
      _es ? 'Descargar comprobante (PDF)' : 'Download receipt (PDF)';
  String get contractSignedOn => _es ? 'Firmado el' : 'Signed on';
  String get contractAllSigned =>
      _es ? 'Todos los contratos están firmados' : 'All contracts are signed';
  String get contractAcceptError => _es
      ? 'No se pudo registrar la firma. Inténtalo de nuevo.'
      : 'Could not record the signature. Please try again.';
  String get contractStaleVersion => _es
      ? 'Este documento se actualizó. Revisa y firma la nueva versión.'
      : 'This document was updated. Please review and sign the new version.';
  String get docLinkContracts => _es ? 'Contratos' : 'Contracts';
  String get contractEsignNote => _es
      ? 'Al firmar, aceptas celebrar este contrato por medios electrónicos (E-SIGN / UETA).'
      : 'By signing, you agree to enter into this contract electronically (E-SIGN / UETA).';

  String obDocSavedMsg(String doc) => _es
      ? '¡Tu $doc se guardó con éxito! Actualízalo subiendo una nueva imagen.'
      : 'Your $doc was successfully saved! Update it by uploading a new image.';
  String obDocLearnMore(String doc) =>
      _es ? 'Conoce más sobre tu $doc' : 'Learn more about your $doc';
  String get obUploadPhoto => _es ? 'Subir foto' : 'Upload photo';
  String get obDocBulletValid => _es
      ? 'El documento debe ser válido y estar vigente'
      : 'The document must be valid and current';
  String get obDocBulletMatch =>
      _es ? 'Debe coincidir con tu vehículo' : 'It must match your vehicle';
  String get obDocBulletNameOnPolicy => _es
      ? 'Tu nombre debe aparecer en la póliza'
      : 'Your name must be listed on the policy';
  String get obDocBulletNotBlurry =>
      _es ? 'La foto no debe estar borrosa' : 'The photo must not be blurry';
  String get obDocBulletCorners => _es
      ? 'Las 4 esquinas del documento deben ser visibles'
      : 'All 4 corners of the document must be visible';
  String get obSignInWithEmail =>
      _es ? 'Inicia sesión con correo' : 'Sign in with email';

  // ── Onboarding intros (textos exactos estilo Lyft) ───────────────
  String get obIntroVehicleTitle =>
      _es ? 'Tengo un vehículo' : 'I have a vehicle';
  String get obIntroVehicleSub => _es
      ? 'Importante: tu vehículo debe ser 2018 o más nuevo y tener un mínimo de 4 puertas y 5 cinturones de seguridad.'
      : 'Heads up: Your vehicle must be 2018 or newer and have a minimum of 4 doors and 5 seatbelts.';
  String get obIntroVehicleButton =>
      _es ? 'Agrega tu vehículo' : 'Add your vehicle';
  String get obIntroPlateTitle =>
      _es ? 'Agrega el número de placa' : 'Add license plate number';
  String get obIntroPlateSub => _es
      ? 'Esto ayudará a los pasajeros a confirmar el viaje correcto'
      : 'This will help passengers confirm the right ride';
  String get obIntroSsnTitle =>
      _es ? 'Agrega tu número de Seguro Social' : 'Add Social Security number';
  String get obIntroSsnSub => _es
      ? 'Lo necesitamos para tu verificación de antecedentes'
      : 'We need it to run your background check';
  String get obIntroLicenseTitle => _es
      ? 'Toma una foto de tu licencia de conducir'
      : "Take a photo of your driver's license";
  String get obIntroLicenseSub => _es
      ? 'La usaremos para confirmar tu identidad'
      : "We'll use this to confirm your identity";
  String get obIntroPhotoTitle =>
      _es ? 'Tómate una foto de perfil' : 'Take a profile photo';
  String get obIntroPhotoSub => _es
      ? 'Tómate una foto de perfil para que los pasajeros te encuentren.'
      : 'Take a profile photo to help passengers find you.';
  // Rider registration photo+gender page (2026-08-25): same title as the
  // driver intro, but the rider's photo helps DRIVERS find them.
  String get riderPhotoSubDrivers => _es
      ? 'Tómate una foto de perfil para ayudar a los conductores a encontrarte.'
      : 'Take a profile photo to help drivers find you.';
  String get genderSectionLabel => _es ? 'Género' : 'Gender';
  String get genderMale => _es ? 'Hombre' : 'Male';
  String get genderFemale => _es ? 'Mujer' : 'Female';
  String get genderOther => _es ? 'Otro' : 'Other';
  String get instructionsTitle => _es ? 'Instrucciones' : 'Instructions';
  String get takePhotoButton => _es ? 'Tomar foto' : 'Take a photo';
  String get uploadFromGalleryButton =>
      _es ? 'Cargar desde la galería' : 'Upload from gallery';
  String get obIntroBackgroundTitle => _es
      ? 'Consentimiento de verificación de antecedentes'
      : 'Background check consent';
  String get obIntroBackgroundSub => _es
      ? 'Necesitamos tu autorización para verificar tus antecedentes'
      : "We'll need your authorization to run a background check";

  // ── Captura: placa ───────────────────────────────────────────────
  String get obPlateScreenTitle =>
      _es ? 'Número de placa' : 'License Plate Number';
  String get obPlateFieldLabel =>
      _es ? 'Número de placa*' : 'License plate number*';
  String get obPlateConfirmLabel =>
      _es ? 'Confirma el número de placa*' : 'Confirm license plate number*';
  String get obPlatesDontMatch => _es
      ? 'Los números de placa no coinciden'
      : 'License plate numbers do not match';
  String get obStateLabel => _es ? 'Estado' : 'State';

  // ── Captura: SSN ─────────────────────────────────────────────────
  String get obSsnScreenTitle =>
      _es ? 'Número de Seguro Social' : 'Social Security Number';
  String get obSsnFieldLabel =>
      _es ? 'Número de Seguro Social*' : 'Social Security number*';
  String get obSsnConfirmLabel =>
      _es ? 'Confirma tu Seguro Social*' : 'Confirm Social Security number*';
  String get obSsnsDontMatch =>
      _es ? 'Los números no coinciden' : 'Social Security numbers do not match';
  String get obSsnSecurityNote => _es
      ? 'Tu SSN está cifrado y solo se usa para tu verificación de antecedentes. Nunca lo compartimos.'
      : 'Your SSN is encrypted and only used to run your background check. We never share it.';
  String get obSsnInvalid => _es
      ? 'Ingresa los 9 dígitos de tu SSN'
      : 'Enter the 9 digits of your SSN';

  // ── Captura: vehículo ────────────────────────────────────────────
  String get obVehicleScreenTitle =>
      _es ? 'Agrega tu vehículo' : 'Add your vehicle';
  String get obVehicleYear => _es ? 'Año' : 'Year';
  String get obVehicleMake => _es ? 'Marca' : 'Make';
  String get obVehicleModel => _es ? 'Modelo' : 'Model';
  String get obVehicleColor => _es ? 'Color' : 'Color';
  // Total seating capacity, driver included — the number the tier
  // classifier reads (a 7-seat SUV is Premium/Black territory).
  String get obVehicleSeats =>
      _es ? 'Asientos (incluido el tuyo)' : 'Seats (including yours)';
  String get obVehicleSeatbelts =>
      _es ? 'Cinturones de seguridad' : 'Seatbelts';

  // ── Captura: licencia (cámara in-app) ────────────────────────────
  String get obLicenseFrontTitle =>
      _es ? 'Frente de la licencia' : "Front of driver's license";
  String get obLicenseFrontText => _es
      ? 'Toma una foto del frente de tu licencia de conducir'
      : "Take photo of driver's license front";
  String get obLicenseFrontHint => _es
      ? 'Asegúrate de que sea clara y legible, sobre una superficie plana y bien iluminada.'
      : "Make sure it's clear and easy to read on a flat, well-lit surface.";
  String get obLicenseBackTitle =>
      _es ? 'Reverso de la licencia' : "Backside of driver's license";
  String get obLicenseBackText => _es
      ? 'Toma una foto del reverso de tu licencia de conducir'
      : "Take photo of driver's license back";
  String get obCameraDeniedTitle =>
      _es ? 'Se necesita la cámara' : 'Camera access needed';
  String get obCameraDeniedMsg => _es
      ? 'Para fotografiar tu licencia, permite el acceso a la cámara en Configuración.'
      : 'To photograph your license, allow camera access in Settings.';
  String get obSubmitButton => _es ? 'Enviar' : 'Submit';

  // ── Captura: foto de perfil ──────────────────────────────────────
  String get obPhotoGuide =>
      _es ? 'Centra tu rostro con buena luz' : 'Center your face in good light';
  String get obUseThisPhoto => _es ? 'Usar esta foto' : 'Use this photo';

  // ── Consentimiento background check (FCRA) ───────────────────────
  String get obBackgroundTitle =>
      _es ? 'Verificación de antecedentes' : 'Background Check';
  String get obIAuthorize => _es ? 'Autorizo' : 'I authorize';
  String get obBackgroundLegal => _es
      ? 'Divulgación y Autorización de Verificación de Antecedentes\n\n'
          '1. Divulgación\n\n'
          'Cruise in Ride, Inc., una corporación de Florida (la "Compañía"), puede obtener informes de consumo sobre ti en relación con tu solicitud para conducir, y tu participación continua como Conductor contratista independiente, en la plataforma Cruiseinride operada por la Compañía.\n\n'
          'La Compañía obtiene estos informes de la siguiente agencia de informes del consumidor:\n\n'
          '• Proveedor: Checkr, Inc.\n'
          '• Agencia de informes del consumidor: Checkr, Inc.\n'
          '• Dirección: 1 Montgomery Street, Suite 2400, San Francisco, CA 94104\n'
          '• Teléfono (gratuito): (844) 824-3257\n\n'
          'Los informes de consumo obtenidos pueden incluir las siguientes categorías, según lo permita la ley:\n\n'
          '• una búsqueda localizadora de antecedentes penales multiestatal/multijurisdiccional (o similar), con validación en la fuente primaria de cualquier registro en el tribunal o agencia de origen antes de ser reportado;\n'
          '• una búsqueda en el registro de delincuentes sexuales, incluido el National Sex Offender Public Website;\n'
          '• un informe de historial de conducción (registros de vehículos motorizados);\n'
          '• un rastreo de SSN y verificación de identidad; y\n'
          '• verificación de licencias, documentos e información de elegibilidad que proporciones.\n\n'
          'Los informes pueden obtenerse antes de que se te autorice a conducir en la plataforma, y al menos una vez cada tres años después mientras la cuenta permanezca activa, o con mayor frecuencia si la ley lo requiere.\n\n'
          '2. Autorización\n\n'
          'Al aceptar este documento electrónicamente, autorizas a la Compañía a obtener informes de consumo sobre ti, ahora y de forma continua mientras tu cuenta permanezca activa, para los fines descritos en la Sección 1, en la máxima medida permitida por la ley.\n\n'
          'Esta autorización es continua y permanece vigente mientras tu cuenta permanezca activa, conforme a la frecuencia descrita en la Sección 1.\n\n'
          'Firma electrónica y aceptación. La Compañía registra cada aceptación con: el ID del documento, la versión del documento, un hash del contenido aceptado, la marca de tiempo UTC de la aceptación, la dirección IP, el user agent, la información del dispositivo y el ID de la cuenta.'
      : 'Background Check Disclosure and Authorization\n\n'
          '1. Disclosure\n\n'
          'Cruise in Ride, Inc., a Florida corporation (the "Company"), may obtain consumer reports about you in connection with your application to drive, and your continued engagement as an independent contractor Driver, on the Cruiseinride platform operated by the Company.\n\n'
          'The Company obtains these reports from the following consumer reporting agency:\n\n'
          '• Vendor: Checkr, Inc.\n'
          '• Consumer reporting agency: Checkr, Inc.\n'
          '• Address: 1 Montgomery Street, Suite 2400, San Francisco, CA 94104\n'
          '• Telephone (toll-free): (844) 824-3257\n\n'
          'The consumer reports obtained may include the following categories, as permitted by law:\n\n'
          '• a multi-state/multi-jurisdiction criminal records locator search (or similar), with primary source validation of any record at the originating court or agency before it is reported;\n'
          '• a sex offender registry search, including the National Sex Offender Public Website;\n'
          '• a driving history (motor vehicle records) report;\n'
          '• an SSN trace and identity verification; and\n'
          '• verification of licenses, documents, and eligibility information you provide.\n\n'
          'Reports may be obtained before you are authorized to drive on the platform, and at least once every three years thereafter while the account remains active, or more frequently if required by law.\n\n'
          '2. Authorization\n\n'
          'By accepting this document electronically, you authorize the Company to obtain consumer reports about you, now and on an ongoing basis while your account remains active, for the purposes described in Section 1, to the fullest extent permitted by law.\n\n'
          'This authorization is ongoing and remains in effect while your account remains active, consistent with the cadence described in Section 1.\n\n'
          'Electronic signature and acceptance. The Company records each acceptance with: the document ID, the document version, a content hash of the document accepted, the UTC timestamp of acceptance, the IP address, the user agent, the device information, and the account ID.';
}

class _SDelegate extends LocalizationsDelegate<S> {
  const _SDelegate();

  @override
  bool isSupported(Locale locale) => ['en', 'es'].contains(locale.languageCode);

  @override
  Future<S> load(Locale locale) async => S(locale);

  @override
  bool shouldReload(covariant LocalizationsDelegate<S> old) => false;
}
