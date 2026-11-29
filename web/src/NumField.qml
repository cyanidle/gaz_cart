/// Numeric entry field for the web tuner: a text input that applies on Enter,
/// taking either decimal separator like the desktop qml/Num singleton does
/// (parseFloat stops at a comma, so the comma is rewritten to a dot first).
/// The parsed value lands in `parsedValue` right before `accepted` fires, so
/// the handler reads it from there — signals here carry no declared payload.
TextInput {
	id: field;

	property real minValue: 0.0;
	property real maxValue: 1.0;
	property int fieldWidth: 90;
	property real parsedValue: 0.0;
	signal accepted;

	width: fieldWidth;
	height: 24;
	horizontalAlignment: BaseInput.AlignHCenter;
	backgroundColor: "#ffffff";
	color: "#222222";
	border: Border { width: 1; color: "#c8ccd0"; }

	constructor: {
		var self = this
		this.element.on("keydown", function(event) {
			if (event.keyCode !== 13)
				return
			event.preventDefault()
			var v = parseFloat(String(self.text).replace(",", "."))
			if (isNaN(v))
				return
			self.parsedValue = v
			self.accepted()
		})
	}
}
