import 'package:flutter_test/flutter_test.dart';
import 'package:noteapp/core/location_resolver.dart';

void main() {
  group('位置识别', () {
    test('读数段里的房号保留，不被水码读数带走', () {
      expect(LocationResolver.resolve('1-2-1801水码2143，关闭水阀', []),
          '1-2-1801');
      expect(LocationResolver.resolve('1-2-2101水码1420，关闭水阀', []),
          '1-2-2101');
    });

    test('关键字贴横杠编号，合成一个位置', () {
      expect(
        LocationResolver.resolve('百家店3-2-101水管坏了', ['百家店']),
        '百家店3-2-101',
      );
    });

    test('关键字贴纯数字才算位置，裸纯数字不认', () {
      expect(LocationResolver.resolve('车位123被占', ['车位']), '车位123');
      expect(LocationResolver.resolve('今天记录123条', ['车位']), '');
    });

    test('裸横杠编号自动识别', () {
      expect(LocationResolver.resolve('4-2-2102 漏水', []), '4-2-2102');
    });

    test('纯文字区域名直接取', () {
      expect(LocationResolver.resolve('幼儿园门口有杂物', ['幼儿园']),
          '幼儿园');
    });

    test('关键字和编号之间夹空格也能贴合', () {
      expect(
        LocationResolver.resolve('公区 2-3-05 照明', ['公区']),
        '公区2-3-05',
      );
    });

    test('空正文返回空', () {
      expect(LocationResolver.resolve('', ['车位']), '');
      expect(LocationResolver.resolve(null, ['车位']), '');
    });
  });
}
