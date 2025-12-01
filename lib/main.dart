import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'services/route_service.dart';
import 'ui/home_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final routeService = RouteService();
  await routeService.init();
  runApp(MyApp(routeService));
}

class MyApp extends StatelessWidget {
  final RouteService routeService;
  MyApp(this.routeService);
  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<RouteService>.value(value: routeService)
      ],
      child: MaterialApp(
        title: 'Average Speed Tracker',
        theme: ThemeData.dark().copyWith(
          scaffoldBackgroundColor: Colors.black,
          primaryColor: Colors.cyanAccent,
        ),
        home: HomePage(),
      ),
    );
  }
}
