# Lo que se sacó del IPA de CODM (v1.0.59, descifrado)

Análisis hecho en Actions con `.github/workflows/analyze_codm.yml` y los
escáneres `tools/ipa_scan.py`, `tools/ipa_deep.py`, `tools/ipa_deep2.py` e
`tools/ipa_pak.py`. El IPA no se guarda en el repo: se descarga en cada
ejecución y los resultados quedan en el resumen del run y en el artifact
`codm-hallazgos`.

## Ficha del juego

- Bundle: `com.activision.callofduty.shooter` (`Payload/cod.app`, ejecutable `cod`, 234 MB).
- Versión 1.0.59 (build 202610300), mínimo iOS 15.
- Solo apaisado: `UIInterfaceOrientationLandscapeRight` y `LandscapeLeft`,
  `UIRequiresFullScreen = true`, barra de estado oculta.
- Esquemas URL declarados: `cod` y `codm` (más `apollourl`, `codmatvi` y los de
  Facebook/Google). AimSense los usa como último recurso para abrir el juego.
- Sin extensiones (`PlugIns` vacío).
- Motor: Unity con IL2CPP (`Data/globalgamemanagers.assets`, `resources.assets`,
  `Data/Managed/Metadata/global-metadata.dat` de 61 MB).

## Datos y assets

- 3284 entradas, 3.0 GB desempaquetados; 2.6 GB son `Data/`.
- Los assets del juego van en tres contenedores propios:
  `Data/Raw/AssetBundle/base/AssetBundle_base_0.pak` (1.9 GB),
  `AssetBundle_base_1.pak` (330 MB) y `AssetBundle_base.pak` (5.5 MB), más un
  índice `AssetBundle_base_packorder.bin` (319 KB).
- El formato de esos `.pak` es propio (cabecera `01 00 00 01 01 02 03 04` +
  tabla de offsets), no UnityFS: UnityPy no los abre tal cual, así que los
  sprites y prefabs del HUD (texturas, colores exactos, posiciones) no salen
  directamente.
- Audio en Wwise (`*.bnk`, 2454 `*.wem`), vídeos `*.mp4` y `Data/Raw/0db.bytes`
  (50 MB) con el índice de assets de datos.
- `resources.assets` (65 MB) solo trae plantillas genéricas de UI y red dots.

## Clases útiles del juego (MonoScript, 8330 nombres)

Nombres que confirman cómo está montado el HUD y la asistencia del propio juego:

- `AimAssistDebugger`, `AimAssistanceCollider`, `AimAssistanceHUD`,
  `AimToLockTargetTask`, `AimToLockTargetTaskConfig`, `AimTarget_Static`,
  `AimingHUDEffectHandler`, `AutoFireModeController`, `AutoFireModeView`.
- `ADSButtonView`, `ADSBtnController`, `SpecialCrossHairConfig`,
  `AimArenaTargetMgr`, `A2DSKillCursorAutoAiming`.
- `ArmorPlatesHudItem`, `ArmorPlatesHudController`,
  `AmmoScaleEffectHandler`, `AmmoSpriteFillAmountEffectHandler`,
  `InGameTutorialHUD`, `ShotOutDpsHUD`, `ActorWorldPosHUD`.
La familia `AimAssistance*` confirma que CODM ya trae su propia asistencia (para
mando y sus ajustes); AimSense no la toca: solo indica con tono y vibración.

## Qué se puede y qué no sacar de aquí

- **Sí**: identidad y esquemas del juego, orientación forzada, nombres de
  clases/sistemas, estructura de datos y audio.
- **Dentro de los `.pak`**: son un contenedor propio con miles de bundles
  `UnityFS` dentro (3347 en `base_0`, 2834 en `base_1`, comprimidos con zstd),
  pero la cabecera de cada bundle va cifrada tras la firma `UnityFS`: UnityPy
  no los abre tal cual. `AssetBundle_base.pak` es el índice de nombres (los
  nombres van con un cifrado simple de letras).
- **Mejor fuente para afinar el detector**: fotogramas reales de CODM en el
  dispositivo (con la difusión activa). Por eso AimSense ahora se auto-ajusta:
  el contador de munición se localiza solo en la banda inferior y se guarda su
  recorte (`Settings.ammoCrop`), y la marca de placa tiene en cuenta el texto
  de color del equipo, no solo el blanco.
