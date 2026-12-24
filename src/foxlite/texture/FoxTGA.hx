package foxlite.texture;

import haxe.io.Bytes;
import lime.graphics.Image;
import lime.graphics.ImageBuffer;
import lime.utils.UInt8Array;

/**
	Decodes `.tga` images, many models use them
**/
class FoxTGA {

	public static function decode(bytes:Bytes):Image {
		if(bytes == null || bytes.length < 18) return null;
		var type = bytes.get(2), mapStart = bytes.getUInt16(3), mapCount = bytes.get(1) == 1 ? bytes.getUInt16(5) : 0, mapSize = (bytes.get(7) + 7) >> 3;
		var width = bytes.getUInt16(12), height = bytes.getUInt16(14), size = (bytes.get(16) + 7) >> 3, flags = bytes.get(17);
		var isPacked = type >= 9, isMapped = type & 3 == 1, isGray = type & 3 == 3;
		if(![1, 2, 3, 9, 10, 11].contains(type) || width == 0 || height == 0 || size < 1 || size > 4 || (isMapped && mapCount == 0)) return null;

		var map = 18 + bytes.get(0), position = map + mapCount * mapSize;
		var data = new UInt8Array(width * height * 4);
		var hasAlpha = false;

		function write(pixel:Int, at:Int, size:Int) {
			var x = pixel % width, y = Std.int(pixel / width);
			if(flags & 0x10 != 0) x = width - 1 - x;
			if(flags & 0x20 == 0) y = height - 1 - y;
			var to = (y * width + x) * 4, alpha = 255;
			if(isGray) {
				data[to] = data[to + 1] = data[to + 2] = bytes.get(at);
				if(size == 2) alpha = bytes.get(at + 1);
			}
			else if(size == 2) {
				var color = bytes.getUInt16(at);
				for(c in 0...3) data[to + c] = Std.int(((color >> (10 - c * 5)) & 31) * 255 / 31);
			}
			else {
				for(c in 0...3) data[to + c] = bytes.get(at + 2 - c);
				if(size == 4) alpha = bytes.get(at + 3);
			}
			if(alpha != 0) hasAlpha = true;
			data[to + 3] = alpha;
		}

		var pixel = 0, count = width * height;
		while(pixel < count) {
			var length = count, isRun = false;
			if(isPacked) {
				if(position >= bytes.length) break;
				var header = bytes.get(position++);
				isRun = header & 0x80 != 0;
				length = (header & 0x7F) + 1;
			}
			for(i in 0...length) {
				if(position + size > bytes.length || pixel >= count) {
					pixel = count;
					break;
				}
				if(!isMapped) write(pixel++, position, size);
				else {
					var index = (size == 1 ? bytes.get(position) : bytes.getUInt16(position)) - mapStart;
					if(index >= 0 && index < mapCount) write(pixel, map + index * mapSize, mapSize);
					pixel++;
				}
				if(!isRun || i == length - 1) position += size;
			}
		}
		// Some have an empty alpha instead of none
		if(!hasAlpha) for(i in 0...count) data[i * 4 + 3] = 255;
		return new Image(new ImageBuffer(data, width, height, 32));
	}
}
