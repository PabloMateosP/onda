import 'package:material_ui/material_ui.dart';

import 'features/library/library_page.dart';
import 'features/player/widgets/mini_player.dart';
import 'features/playlists/playlists_page.dart';
import 'features/search/search_page.dart';
import 'features/settings/diagnostics_page.dart';

class OndaApp extends StatelessWidget {
  const OndaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Onda',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1DB954),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF121212),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Color(0xFF121212),
          indicatorColor: Color(0xFF23382A),
        ),
      ),
      home: const OndaShellPage(),
    );
  }
}

class OndaShellPage extends StatefulWidget {
  const OndaShellPage({super.key});

  @override
  State<OndaShellPage> createState() => _OndaShellPageState();
}

class _OndaShellPageState extends State<OndaShellPage> {
  int _index = 0;

  late final List<Widget> _pages = <Widget>[
    const LibraryPage(),
    const PlaylistsPage(),
    SearchPage(onGoToLibrary: () => setState(() => _index = 0)),
    const DiagnosticsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: IndexedStack(
              index: _index,
              children: _pages,
            ),
          ),
          const MiniPlayer(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_music_outlined),
            selectedIcon: Icon(Icons.library_music_rounded),
            label: 'Biblioteca',
          ),
          NavigationDestination(
            icon: Icon(Icons.queue_music_outlined),
            selectedIcon: Icon(Icons.queue_music_rounded),
            label: 'Playlists',
          ),
          NavigationDestination(
            icon: Icon(Icons.search_outlined),
            selectedIcon: Icon(Icons.search_rounded),
            label: 'Buscar',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune_rounded),
            label: 'Ajustes',
          ),
        ],
      ),
    );
  }
}
