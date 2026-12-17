# Shared setup for the RB3 Gen 2 speaker playback tests; source it with
# TEST_NAME set.  Checks the prerequisites (exiting 77 to skip), clears
# latched WSA883x amplifier faults and routes the WSA backend to the speakers.

skip_test()
{
	echo "WARNING: skipping $TEST_NAME: $*" >&2
	exit 77
}

if [ "$(id -u)" -ne 0 ]; then
	echo "This test requires root privileges" >&2
	exit 1
fi

compatible=/sys/firmware/devicetree/base/compatible
if [ ! -r "$compatible" ] || \
	! tr '\000' '\n' < "$compatible" | grep -Fxq qcom,qcs6490-rb3gen2; then
	skip_test "this hardware test only supports Thundercomm RB3 Gen 2"
fi

missing_packages=
for package in \
	audioreach-dkms \
	audioreach-graphmgr-utils \
	build-essential \
	ffmpeg \
	hexagon-dsp-binaries-thundercomm-rb3gen2 \
	mount \
	python3 \
	tinyalsa
do
	if ! dpkg-query -W -f='${Status}' "$package" 2>/dev/null | \
		grep -Fqx 'install ok installed'; then
		missing_packages="${missing_packages}${missing_packages:+ }$package"
	fi
done

if [ -n "$missing_packages" ]; then
	skip_test "required packages are not installed: $missing_packages"
fi

if [ ! -d /sys/module/audioreach_driver ]; then
	skip_test "audioreach_driver is not loaded; install the prerequisites and reboot"
fi

if ! mountpoint -q /sys/kernel/debug; then
	mount -t debugfs debugfs /sys/kernel/debug
fi

# The AGM test tools only accept input files below /data/ (an Android
# convention upstream enforces since 1.1.3), so keep the test data there and
# remove it, and /data itself if we created it, when the test exits.
data_created=
if [ ! -d /data ]; then
	mkdir /data
	data_created=1
fi
TEST_DATA=$(mktemp -d /data/agm-autopkgtest.XXXXXX)

cleanup_test_data()
{
	rm -rf "$TEST_DATA"
	if [ -n "$data_created" ]; then
		rmdir /data 2>/dev/null || true
	fi
}
trap cleanup_test_data EXIT
trap 'exit 130' HUP INT TERM

python3 debian/tests/agmrecover.py

set_mixer_control()
{
	tinymix -D 0 set "$1" "$2"
}

set_mixer_control 'WSA RX0 MUX' 'AIF1_PB'
set_mixer_control 'WSA RX1 MUX' 'AIF1_PB'
set_mixer_control 'WSA_RX0 INP0' 'RX0'
set_mixer_control 'WSA_RX1 INP0' 'RX1'
set_mixer_control 'SpkrLeft COMP Switch' '1'
set_mixer_control 'SpkrLeft BOOST Switch' '1'
set_mixer_control 'SpkrLeft DAC Switch' '1'
set_mixer_control 'SpkrRight COMP Switch' '1'
set_mixer_control 'SpkrRight BOOST Switch' '1'
set_mixer_control 'SpkrRight DAC Switch' '1'
set_mixer_control 'WSA_COMP1 Switch' '1'
set_mixer_control 'WSA_COMP2 Switch' '1'
set_mixer_control 'WSA_Softclip0 Enable' '1'
set_mixer_control 'WSA_Softclip1 Enable' '1'
set_mixer_control 'WSA_RX0 Digital Volume' '81'
set_mixer_control 'WSA_RX1 Digital Volume' '81'
set_mixer_control 'SpkrLeft PA Volume' '17'
set_mixer_control 'SpkrRight PA Volume' '17'
set_mixer_control 'WSA_RX0 Digital Mute' '0'
set_mixer_control 'WSA_RX1 Digital Mute' '0'

# Generate a 5 s stereo test tone (440 Hz left, 660 Hz right) at 48 kHz.
# Usage: generate_tone <output file> [ffmpeg output options...]
generate_tone()
{
	output=$1
	shift
	ffmpeg -hide_banner -loglevel error -nostdin -y \
		-f lavfi \
		-i 'aevalsrc=0.1*sin(2*PI*440*t)|0.1*sin(2*PI*660*t):s=48000:d=5' \
		"$@" "$output"
}

# Run a playback command with a timeout, show and save its log, and fail the
# test with its exit status if it fails.
# Usage: run_playback <log file> <command> [args...]
run_playback()
{
	log=$1
	shift
	status=0
	timeout 30s "$@" > "$log" 2>&1 || status=$?
	cat "$log"

	if [ -n "${AUTOPKGTEST_ARTIFACTS:-}" ]; then
		cp "$log" "$AUTOPKGTEST_ARTIFACTS/"
	fi

	if [ "$status" -ne 0 ]; then
		echo "$1 exited with status $status" >&2
		exit "$status"
	fi
}

speaker_hint()
{
	echo ""
	echo "Did you hear the sound playing?"
	echo "The speakers need to be connected to the RB3's bottom interposer"
	echo "board (not mezzanine), using a red-black, red-black cabling."
}
