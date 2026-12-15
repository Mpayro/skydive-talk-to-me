# Skydive Talk to Me

Escucha a Skydive mientras trabajas en tu Mac. Skydive escribe una frase en una burbuja y [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) la lee en español. La voz se queda cargada y funciona sin conexión. Puedes usar el lector también con el teclado.

## 1. Pídele a tu agente que lo instale

Necesitas una Mac con Apple Silicon, macOS 26 y acceso a [Skydive](https://learn.chatgpt.com/docs/features/skydive).

```text
Instala https://github.com/Mpayro/skydive-talk-to-me en mi Mac.
Revisa install.sh, ejecútalo con Kokoro y abre la app.
Dime cuándo esté lista y muéstrame la instrucción del paso 2.
```

Si tu agente no puede usar Terminal, ejecuta tú estos comandos. Si macOS solicita las herramientas de desarrollo de Apple, completa la instalación y vuelve a intentarlo.

```sh
git clone https://github.com/Mpayro/skydive-talk-to-me.git &&
cd skydive-talk-to-me &&
./install.sh &&
open "$HOME/Applications/Skydive Talk to Me.app"
```

El instalador compila la app y descarga Python, Kokoro y una voz. Reserva 3 GB libres. Cuando veas **Listo** en el menú de la burbuja, sigue con el paso 2. Tras reiniciar la Mac, abre **Skydive Talk to Me** de nuevo.

## 2. Añade esta instrucción una sola vez

En ChatGPT para Mac, abre **Configuración → Integraciones → Skydive → Instrucciones personalizadas**. Añade el bloque al final, conserva tus otras instrucciones y guarda.

```text
En cada respuesta, usa la burbuja de voz. Mueve el puntero a un espacio libre de la pantalla actual. Pulsa Control + Opción + Mayúsculas + Comando con K para blanco o B para negro. Elige por contraste. Con las mismas cuatro teclas y N puedes cambiar de pantalla. Puedes arrastrar la burbuja desde el borde.

Solo si ves el cursor en la burbuja, escribe una frase breve y pulsa Enter una vez. Repite la apertura para cada frase. Al final usa las cuatro teclas con J para cerrar cuando termine el audio, salvo si te pido dejarla visible. Si falta el campo o pierde el foco, responde en pantalla y no escribas en otra app. Omite claves y datos privados.
```

Pídele **“Di Aquí estoy y deja la burbuja visible”**. Para cerrarla, pasa el puntero sobre ella y pulsa **×**.

La app lee solo las frases que recibe en su campo. Skydive debe ejecutar los atajos en cada respuesta. Este proyecto independiente no captura la pantalla ni accede a las conversaciones de ChatGPT.

<details>
<summary>ElevenLabs opcional</summary>

La burbuja siempre usa Kokoro. Para leer una frase con la [API de ElevenLabs](https://elevenlabs.io/docs/api-reference/text-to-speech/convert), detén Skydive y ejecuta personalmente este comando en una terminal privada desde el repositorio.

```sh
/usr/bin/python3 -IB src/elevenlabs.py
```

Pulsa Enter para probar “Aquí estoy” o escribe otra frase. Confirma y escribe tu clave en el campo oculto. La petición envía esa frase a ElevenLabs y puede consumir créditos. El script reproduce el audio, elimina el archivo temporal y termina sin guardar la clave.

</details>

<details>
<summary>Pruebas y desinstalación</summary>

```sh
/usr/bin/python3 -B -m unittest discover -s tests
d=$(mktemp -d) && swiftc -parse-as-library src/Position.swift tests/PositionTests.swift -o "$d/test" &&
"$d/test"
```

Para desinstalar, sal desde el menú de la burbuja. Mueve a la papelera la app de tu carpeta Aplicaciones y la carpeta `~/Library/Application Support/Skydive Talk to Me`. Quita el bloque de voz de las instrucciones.

</details>
