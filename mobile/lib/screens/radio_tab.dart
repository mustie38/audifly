import 'package:flutter/material.dart';

import '../services/audio_controller.dart';
import '../services/radio_service.dart';

class RadioTab extends StatefulWidget {
  final AudioController controller;

  const RadioTab({super.key, required this.controller});

  @override
  State<RadioTab> createState() => _RadioTabState();
}

class _RadioTabState extends State<RadioTab> {
  static const _presets = <({String label, String country, String tag})>[
    (label: '🇹🇷 Türkiye', country: 'TR', tag: ''),
    (label: '⭐ Favoriler', country: '_FAV_', tag: ''),
    (label: '🎵 Pop', country: '', tag: 'pop'),
    (label: '🎸 Rock', country: '', tag: 'rock'),
    (label: '☕ Lo-Fi', country: '', tag: 'lofi'),
    (label: '🎷 Jazz', country: '', tag: 'jazz'),
    (label: '🔥 Rap', country: '', tag: 'rap'),
  ];

  final TextEditingController _searchCtrl = TextEditingController();
  int _selectedPreset = 0;
  bool _loading = false;
  List<RadioStation> _stations = const [];

  @override
  void initState() {
    super.initState();
    _loadPreset(0);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPreset(int idx) async {
    setState(() {
      _selectedPreset = idx;
    });
    final p = _presets[idx];
    if (p.country == '_FAV_') {
      setState(() {
        _stations = List<RadioStation>.from(widget.controller.favoriteRadios);
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    final res = await widget.controller.radio.search(
      countryCode: p.country,
      tag: p.tag,
      limit: 35,
    );
    if (!mounted) return;
    setState(() {
      _stations = res;
      _loading = false;
    });
  }

  Future<void> _searchByText(String q) async {
    if (q.trim().isEmpty) {
      await _loadPreset(_selectedPreset);
      return;
    }
    setState(() => _loading = true);
    final res = await widget.controller.radio.search(query: q.trim(), limit: 35);
    if (!mounted) return;
    setState(() {
      _stations = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final t = ctrl.theme;
    final showingFavs = _presets[_selectedPreset].country == '_FAV_';
    final displayList =
        showingFavs ? ctrl.favoriteRadios : _stations;

    return Column(
      children: [
        SizedBox(
          height: 46,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            scrollDirection: Axis.horizontal,
            itemCount: _presets.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => ChoiceChip(
              label: Text(_presets[i].label),
              selected: i == _selectedPreset,
              selectedColor: t.accent,
              backgroundColor: t.surface,
              onSelected: (_) => _loadPreset(i),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          child: TextField(
            controller: _searchCtrl,
            textInputAction: TextInputAction.search,
            onSubmitted: _searchByText,
            decoration: InputDecoration(
              hintText: 'Radyo istasyonu ara (örn: Power, Kral, Metro)…',
              prefixIcon: const Icon(Icons.radio, size: 20),
              suffixIcon: IconButton(
                icon: const Icon(Icons.search, size: 20),
                onPressed: () => _searchByText(_searchCtrl.text),
              ),
              isDense: true,
              filled: true,
              fillColor: t.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : displayList.isEmpty
                  ? Center(
                      child: Text(
                        showingFavs
                            ? 'Henüz favori radyon yok.\nİstasyonların yanındaki ♡ kalbe dokun.'
                            : 'İstasyon bulunamadı.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView.builder(
                      itemCount: displayList.length,
                      itemBuilder: (_, i) {
                        final st = displayList[i];
                        final isPlaying = ctrl.currentRadio?.id == st.id;
                        final isFav = ctrl.isFavoriteRadio(st.id);
                        return ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              width: 44,
                              height: 44,
                              color: isPlaying ? t.accent : t.surface,
                              child: (st.favicon != null &&
                                      st.favicon!.startsWith('http'))
                                  ? Image.network(
                                      st.favicon!,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => const Icon(
                                          Icons.radio,
                                          color: Colors.white70),
                                    )
                                  : const Icon(Icons.radio,
                                      color: Colors.white70),
                            ),
                          ),
                          title: Text(
                            st.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: isPlaying
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              color: isPlaying ? t.accentLight : Colors.white,
                            ),
                          ),
                          subtitle: Text(
                            st.tags.isNotEmpty
                                ? '${st.country} • ${st.tags}'
                                : st.country,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12),
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              isFav ? Icons.favorite : Icons.favorite_border,
                              color: isFav
                                  ? const Color(0xFFFF6B8A)
                                  : Colors.white54,
                              size: 20,
                            ),
                            onPressed: () async {
                              await ctrl.toggleFavoriteRadio(st);
                              if (mounted) setState(() {});
                            },
                          ),
                          onTap: () => ctrl.playRadioStation(st),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}
