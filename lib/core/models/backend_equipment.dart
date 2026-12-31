enum EquipmentEventType {
  change('Изменение карточки'),
  maintenance('Техническое обслуживание'),
  fault('Неисправность'),
  replacement('Замена');

  const EquipmentEventType(this.label);
  final String label;
}

class EquipmentFields {
  const EquipmentFields({
    required this.categoryId,
    required this.model,
    required this.quantity,
    this.serialNumber,
    this.condition,
  });

  factory EquipmentFields.fromJson(Map<String, dynamic> json) =>
      EquipmentFields(
        categoryId: json['category_id'] as String,
        model: json['model'] as String,
        quantity: json['quantity'] as int,
        serialNumber: json['serial_number'] as String?,
        condition: json['condition'] as String?,
      );

  final String categoryId;
  final String model;
  final int quantity;
  final String? serialNumber;
  final String? condition;

  Map<String, dynamic> toJson() => {
    'category_id': categoryId,
    'model': model,
    'quantity': quantity,
    'serial_number': serialNumber,
    'condition': condition,
  };
}

class EquipmentRecord {
  const EquipmentRecord({
    required this.id,
    required this.stationId,
    required this.categoryName,
    required this.fields,
    required this.version,
    required this.updatedAt,
    required this.updatedBy,
  });

  factory EquipmentRecord.fromJson(Map<String, dynamic> json) =>
      EquipmentRecord(
        id: json['id'] as String,
        stationId: json['station_id'] as String,
        categoryName: json['category_name'] as String,
        fields: EquipmentFields.fromJson(json),
        version: json['version'] as int,
        updatedAt: DateTime.parse(json['updated_at'] as String),
        updatedBy: json['updated_by'] as String?,
      );

  final String id;
  final String stationId;
  final String categoryName;
  final EquipmentFields fields;
  final int version;
  final DateTime updatedAt;
  final String? updatedBy;
}

class EquipmentEventInput {
  const EquipmentEventInput({
    required this.id,
    required this.type,
    required this.note,
    this.requestId,
    this.maintenanceId,
  });

  final String id;
  final EquipmentEventType type;
  final String note;
  final String? requestId;
  final String? maintenanceId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'event_type': type.name,
    'note': note,
    'request_id': ?requestId,
    'maintenance_id': ?maintenanceId,
  };
}

class EquipmentEvent {
  const EquipmentEvent({
    required this.id,
    required this.equipmentId,
    required this.equipmentModel,
    required this.type,
    required this.occurredAt,
    this.actorName,
    this.before,
    this.after,
    this.note,
    this.requestId,
    this.maintenanceId,
  });

  factory EquipmentEvent.fromJson(Map<String, dynamic> json) {
    final details = json['details'] as Map<String, dynamic>;
    return EquipmentEvent(
      id: json['id'] as String,
      equipmentId: json['equipment_id'] as String,
      equipmentModel: json['equipment_model'] as String?,
      type: EquipmentEventType.values.byName(json['event_type'] as String),
      occurredAt: DateTime.parse(json['occurred_at'] as String),
      actorName: json['actor_name'] as String?,
      before: details['before'] as Map<String, dynamic>?,
      after: details['after'] as Map<String, dynamic>?,
      note: details['note'] as String?,
      requestId: json['request_id'] as String?,
      maintenanceId: json['maintenance_id'] as String?,
    );
  }

  final String id;
  final String equipmentId;
  final String? equipmentModel;
  final EquipmentEventType type;
  final DateTime occurredAt;
  final String? actorName;
  final Map<String, dynamic>? before;
  final Map<String, dynamic>? after;
  final String? note;
  final String? requestId;
  final String? maintenanceId;
}
