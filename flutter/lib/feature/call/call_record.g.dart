// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'call_record.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CallRecord _$CallRecordFromJson(Map<String, dynamic> json) => CallRecord(
  caller: json['caller'] as String,
  callee: json['callee'] as String,
  status: json['status'] as String,
  mode: $enumDecodeNullable(_$CallModeEnumMap, json['mode']) ?? CallMode.manual,
);

Map<String, dynamic> _$CallRecordToJson(CallRecord instance) =>
    <String, dynamic>{
      'caller': instance.caller,
      'callee': instance.callee,
      'status': instance.status,
      'mode': _$CallModeEnumMap[instance.mode]!,
    };

const _$CallModeEnumMap = {CallMode.voip: 'voip', CallMode.manual: 'manual'};
