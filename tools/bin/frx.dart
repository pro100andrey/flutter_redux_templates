import 'dart:io';

import 'package:tools/src/command_runner.dart';
import 'package:tools/src/util/process_output.dart';

Future<void> main(List<String> args) async =>
    exit(await withOutput(() => FrxRunner().runFrx(args)));
