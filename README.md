# Lentes Claude

App personal para iPhone: haces una pregunta por el micrófono de tus Ray-Ban Meta, la app toma
una foto con su cámara, se la envía a Claude y lee la respuesta en los lentes.

## Instalar

Necesitas Xcode 26.4 o posterior y un iPhone con iOS 17.2 o posterior.

1. Abre `LentesClaude.xcodeproj` y espera a que Xcode descargue el SDK de Meta (1.2.0).
2. En el target **LentesClaude > Signing & Capabilities**, elige tu equipo y cambia
   `com.example.lentesclaude` por un identificador tuyo.
3. Conecta el iPhone, elígelo como destino y pulsa **Run**. En el simulador no hay lentes.

La capacidad *Hotspot Configuration*, que usa el video por Wi-Fi, normalmente pide una cuenta de
pago del Apple Developer Program. Si Xcode rechaza la firma, mira "Sin cuenta de pago".

## Primer uso

1. **Agregar clave de API**: pega tu clave de [platform.claude.com](https://platform.claude.com).
2. **Vincular lentes**: abre Meta AI, apruebas la app y regresas.
3. **Encender cámara**, con los lentes puestos. La primera vez pide permiso de cámara en Meta AI
   y permiso para unirse a la red Wi-Fi de los lentes. Acepta ambos.
4. **Preguntar**: habla y espera. Al callarte un segundo y medio, la pregunta se envía sola.

Deja activados los datos móviles: con la cámara encendida, el iPhone se une al Wi-Fi de los
lentes, que no tiene internet.

## Límites

- La app debe estar abierta. Al salir de ella se cierra la cámara.
- Se pregunta con el botón del iPhone; no responde a "Hey Meta" ni al toque de los lentes.
- Es para uso personal. La clave vive en el llavero del iPhone; si compartes la app, pon un
  servidor en medio.

## Privacidad y costo

- La foto y el texto de la pregunta van a Anthropic. El modelo, `claude-opus-5-6`, requiere que
  Anthropic conserve los datos 30 días.
- El audio lo transcribe Apple: en el iPhone si tiene el idioma disponible, si no en sus servidores.
- Se reenvían las últimas 4 preguntas con sus fotos para mantener el hilo, y eso se cobra.
  "Nueva conversación" lo reinicia.
- El modelo y las instrucciones están en `ClaudeProtocol.swift`; el historial, en `Assistant.swift`.

## Problemas comunes

| Síntoma | Qué revisar |
|---|---|
| No encuentra el micrófono | Lentes puestos y conectados en Ajustes > Bluetooth |
| La cámara no inicia | Red local activada para la app y Wi-Fi de los lentes aceptado |
| La cámara funciona, pero Claude no contesta | Datos móviles activados |
| No se puede vincular | Modo desarrollador activo en Meta AI y conexión a internet |

### Sin cuenta de pago

Meta tiene una vía alterna por Bluetooth clásico, más lenta. No la he probado con esta app:

1. Quita las dos capacidades de Wi-Fi en **Signing & Capabilities**.
2. En `LentesClaude-Info.plist`, agrega `external-accessory` a `UIBackgroundModes` y la clave
   `UISupportedExternalAccessoryProtocols` con el valor `com.meta.ar.wearable`.
3. En el mismo archivo, borra `NSLocalNetworkUsageDescription` y `NSBonjourServices`.
