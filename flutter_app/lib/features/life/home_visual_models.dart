/// Furniture actions supplied by the life-home API. Placement belongs to the 3D scene.
class Furniture {
  const Furniture(this.key, this.name, this.action);

  final String key;
  final String name;
  final String? action;

  factory Furniture.fromMap(Map<String, dynamic> m) => Furniture(
        m['key'] as String? ?? '',
        m['name'] as String? ?? '',
        m['action'] as String?,
      );
}

class Room {
  final String id;
  final String name;
  final List<Furniture> furniture;
  const Room(this.id, this.name, this.furniture);
  factory Room.fromMap(Map<String, dynamic> m) => Room(
        m['id'] as String? ?? '',
        m['name'] as String? ?? '',
        ((m['furniture'] as List?) ?? const [])
            .map((e) => Furniture.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

