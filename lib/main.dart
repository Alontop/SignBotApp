import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_bluetooth_serial/flutter_bluetooth_serial.dart';
import 'package:permission_handler/permission_handler.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  //Permiso de bluetooth
  await _requestBluetoothPermissions();

  runApp(const SignBotApp());
}

//Función para pedir permisos Bluetooth
Future<void> _requestBluetoothPermissions() async {
  if (await Permission.bluetoothScan.isDenied) {
    await Permission.bluetoothScan.request();
  }
  if (await Permission.bluetoothConnect.isDenied) {
    await Permission.bluetoothConnect.request();
  }
  if (await Permission.bluetooth.isDenied) {
    await Permission.bluetooth.request();
  }
  if (await Permission.location.isDenied) {
    await Permission.location.request();
  }
}

class SignBotApp extends StatelessWidget {
  const SignBotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'SignBot App',
      theme: ThemeData(primarySwatch: Colors.deepPurple),
      home: const VoiceToTextPage(),
    );
  }
}

class VoiceToTextPage extends StatefulWidget {
  const VoiceToTextPage({super.key});

  @override
  _VoiceToTextPageState createState() => _VoiceToTextPageState();
}

class _VoiceToTextPageState extends State<VoiceToTextPage> {
  late stt.SpeechToText _speech;
  bool _isListening = false;
  String _text = "Presiona el micrófono y empieza a hablar...";
  double _confidence = 1.0;

  BluetoothConnection? connection;
  bool _isConnected = false;
  bool _isConnecting = false;
  String statusText = "Signbot Desconectado :((";

  String _ultimaLetra = "";
  Timer? _pingTimer; //Mantener la conexión activa

  final List<List<Color>> _gradients = [
    [Colors.deepPurple, Colors.blueAccent],
    [Colors.pinkAccent, Colors.orangeAccent],
    [Colors.teal, Colors.greenAccent],
  ];
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _speech = stt.SpeechToText();

    //Pedir permisos y conectar Bluetooth
    _initBluetooth();

    //Efecto del fondo de pantalla (cambia cada 10 segundos)
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 10));
      if (mounted) {
        setState(() {
          _index = (_index + 1) % _gradients.length;
        });
      }
      return true;
    });
  }

  //Inicializar Bluetooth
  Future<void> _initBluetooth() async {
    await _requestBluetoothPermissions();
    _connectToSignbot();
  }

  //Conexión automática al módulo HC05 - SIGNBOT
  Future<void> _connectToSignbot() async {
    try {
      setState(() {
        _isConnecting = true;
        statusText = "Buscando Signbot...";
      });

      BluetoothState state = await FlutterBluetoothSerial.instance.state;
      if (state != BluetoothState.STATE_ON) {
        await FlutterBluetoothSerial.instance.requestEnable();
      }

      List<BluetoothDevice> devices =
      await FlutterBluetoothSerial.instance.getBondedDevices();

      BluetoothDevice? signbot;
      for (var d in devices) {
        if (d.name != null && d.name!.toUpperCase() == "SIGNBOT") {
          signbot = d;
          break;
        }
      }

      if (signbot == null) {
        setState(() {
          _isConnecting = false;
          _isConnected = false;
          statusText = "No se pudo establecer conexión con Signbot :((";
        });
        return;
      }

      connection = await BluetoothConnection.toAddress(signbot.address);
      setState(() {
        _isConnected = true;
        _isConnecting = false;
        statusText = "Conectado a ${signbot!.name}";
      });

      //Escuchar datos
      connection!.input!.listen((data) {
        print('Datos recibidos: ${String.fromCharCodes(data)}');
      }).onDone(() {
        setState(() {
          _isConnected = false;
          statusText = "Signbot Desconectado :(";
          _ultimaLetra = "";
        });
      });

      //Mantener la conexión viva
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
        if (connection != null && connection!.isConnected) {
          try {
            connection!.output.add(Uint8List.fromList([0]));
            connection!.output.allSent;
            print("Ping enviado para mantener la conexión");
          } catch (e) {
            print("Error al enviar ping: $e");
          }
        } else {
          print("Intentando reconexión automática...");
          _connectToSignbot();
        }
      });
    } catch (e) {
      setState(() {
        _isConnecting = false;
        _isConnected = false;
        statusText = "Error al conectar: $e";
      });
      print("Error completo: $e");
    }
  }

  //Enviar comando al Arduino
  void _sendCommand(String command) async {
    if (connection != null && connection!.isConnected) {
      connection!.output.add(Uint8List.fromList(command.codeUnits));
      await connection!.output.allSent;
      print("Comando enviado: $command");
    } else {
      print("Bluetooth no conectado");
      setState(() => statusText = "Bluetooth no conectado");
    }
  }

  //Escuchar micrófono (comando “letra A”, “letra B”, etc.)
  void _listen() async {
    if (!_isListening) {
      bool available = await _speech.initialize(
        onStatus: (val) {
          if (val == "notListening" || val == "done") {
            setState(() => _isListening = false);
          }
        },
        onError: (val) => print('Error: $val'),
      );

      if (available) {
        setState(() => _isListening = true);
        _speech.listen(
          listenMode: stt.ListenMode.dictation,
          onResult: (val) {
            setState(() {
              _text = val.recognizedWords;
              if (val.hasConfidenceRating && val.confidence > 0) {
                _confidence = val.confidence;
              }
            });

            //Procesar comando "letra X"
            String comando = _text.trim().toLowerCase();
            if (comando.startsWith("letra ")) {
              String letra = comando.substring(6).trim().toUpperCase();

              if (letra.length == 1 &&
                  letra.codeUnitAt(0) >= 65 &&
                  letra.codeUnitAt(0) <= 90) {
                if (letra != _ultimaLetra) {
                  _ultimaLetra = letra;
                  _sendCommand(letra);
                  print("Letra enviada: $letra");
                } else {
                  print("Letra repetida ignorada: $letra");
                }

                _speech.stop();
                setState(() => _isListening = false);
              }
            }
          },
        );
      }
    } else {
      setState(() => _isListening = false);
      _speech.stop();
    }
  }

  @override
  void dispose() {
    _pingTimer?.cancel(); //
    connection?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AnimatedContainer(
        duration: const Duration(seconds: 5),
        curve: Curves.easeInOut,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: _gradients[_index],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Título
              Padding(
                padding: const EdgeInsets.all(50.0),
                child: Column(
                  children: [
                    const Text(
                      "SignBot App",
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      statusText,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),

              // Texto reconocido
              Center(
                child: Card(
                  color: Colors.white.withOpacity(0.85),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Container(
                    width: MediaQuery.of(context).size.width * 0.85,
                    height: MediaQuery.of(context).size.height * 0.4,
                    padding: const EdgeInsets.all(20.0),
                    child: SingleChildScrollView(
                      child: Text(
                        _text,
                        style: const TextStyle(
                          fontSize: 15,
                          color: Colors.black87,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Botón micrófono
              Padding(
                padding: const EdgeInsets.only(bottom: 65.0),
                child: GestureDetector(
                  onTap: _listen,
                  child: CircleAvatar(
                    radius: 45,
                    backgroundColor:
                    _isListening ? Colors.white60 : Colors.black54,
                    child: Icon(
                      _isListening ? Icons.mic : Icons.mic_none,
                      color: _isListening ? Colors.black : Colors.white,
                      size: 40,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
