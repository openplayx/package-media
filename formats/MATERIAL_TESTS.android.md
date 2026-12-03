# 素材测试总入口清单

平台：android；完整基线 414 项。

必须通过 395 项；允许失败 10 项；待验证 9 项。
同一素材在不同引擎下是不同用例，基线不会跨引擎套用。

`pass` 必须通过；`allow_failure` 允许准备或播放失败，仍逐项记录。
`unverified` 尚无本平台证据；新失败需要分析，会使整体失败，不会自动加入豁免。
必须通过项的准备失败或播放失败使整体失败；任何漏记结果、崩溃或超时也使整体失败。

历史临时 Jellyfin 网关服务的四项流程检查另需服务环境，详见基线的 `outside_material_scope`。

| 测试组 | 准备入口 | 必须通过 | 允许失败 | 待验证 |
|---|---|---:|---:|---:|
| formats | `tool/prepare_samples.py` | 167 | 4 | 9 |
| public | `tool/prepare_public_corpus.py` | 200 | 6 | 0 |
| advanced | `tool/prepare_advanced.py` | 3 | 0 | 0 |
| subtitles_playlists | `tool/prepare_backlog_coverage.py` | 10 | 0 | 0 |
| playlists_asx | `tool/prepare_failed_fixes.py` | 1 | 0 | 0 |
| disc_hd_audio | `tool/prepare_batch12_tests.py` | 11 | 0 | 0 |
| iso | `tool/prepare_iso_tests.py` | 3 | 0 | 0 |

| 测试组 | 引擎 | 用例 | 要求 | 基线依据 |
|---|---|---|---|---|
| advanced | auto | advanced-bluray | pass |  |
| advanced | auto | advanced-dvd | pass |  |
| advanced | auto | advanced-hdr10plus | pass |  |
| subtitles_playlists | auto | backlog-all-246-strm | pass |  |
| subtitles_playlists | auto | backlog-all-311-srt | pass |  |
| subtitles_playlists | auto | backlog-all-312-ass | pass |  |
| subtitles_playlists | auto | backlog-all-313-ssa | pass |  |
| subtitles_playlists | auto | backlog-all-314-vtt | pass |  |
| subtitles_playlists | auto | backlog-all-315-vobsub | pass |  |
| subtitles_playlists | auto | backlog-all-316-pgs | pass |  |
| subtitles_playlists | auto | backlog-all-317-mks | pass |  |
| subtitles_playlists | auto | backlog-all-318-sami | pass |  |
| subtitles_playlists | auto | backlog-all-369-pls | pass |  |
| disc_hd_audio | auto | audio-adp-gamecube | pass |  |
| disc_hd_audio | auto | audio-afc-gamecube | pass |  |
| disc_hd_audio | auto | audio-dolby-atmos-truehd | pass |  |
| disc_hd_audio | auto | audio-dtshd-ma | pass |  |
| disc_hd_audio | auto | audio-dtsx-714 | pass |  |
| disc_hd_audio | auto | container-bivx-dual-audio | pass |  |
| disc_hd_audio | auto | disc-bin-dvd | pass |  |
| disc_hd_audio | auto | disc-ifo-dvd | pass |  |
| disc_hd_audio | auto | disc-img-dvd | pass |  |
| disc_hd_audio | auto | disc-nrg-dvd | pass |  |
| disc_hd_audio | auto | split-001-mkv | pass |  |
| playlists_asx | auto | fix-all-234-asx | pass |  |
| formats | auto | 3g2-h263-aac | pass |  |
| formats | auto | 3gp-aac-audio | pass |  |
| formats | auto | 3gp-h263-aac | pass |  |
| formats | auto | aac-adts | pass |  |
| formats | auto | ac3 | pass |  |
| formats | auto | adx | pass |  |
| formats | auto | aif-pcm | pass |  |
| formats | auto | aifc-pcm-le | pass |  |
| formats | auto | amv | pass |  |
| formats | auto | asf-wmv2-wmav2 | pass |  |
| formats | auto | ast | pass |  |
| formats | auto | asx-mp4 | pass |  |
| formats | auto | au-pcm | pass |  |
| formats | auto | avi-mpeg4sp-mp3 | pass |  |
| formats | auto | cue-wav | pass |  |
| formats | auto | divx-mpeg4asp-mp3 | pass |  |
| formats | auto | dts | pass |  |
| formats | auto | dv-pal | pass |  |
| formats | auto | eac3 | pass |  |
| formats | auto | ec3 | pass |  |
| formats | auto | ext-all-224-rec | pass |  |
| formats | auto | ext-all-226-ty | pass |  |
| formats | auto | ext-all-243-svq3 | pass |  |
| formats | auto | ext-all-244-viv | allow_failure | Upstream FFmpeg/VLC lacks Vivo (.viv) decoder support |
| formats | auto | ext-all-245-vp3 | pass |  |
| formats | auto | ext-all-252-mac | pass |  |
| formats | auto | ext-all-266-ra | pass |  |
| formats | auto | ext-all-268-mpp | pass |  |
| formats | auto | ext-all-269-mp+ | pass |  |
| formats | auto | ext-all-271-vox | pass |  |
| formats | auto | ext-all-332-xm | pass |  |
| formats | auto | ext-all-333-it | pass |  |
| formats | auto | ext-all-334-s3m | pass |  |
| formats | auto | ext-all-335-nsf | pass |  |
| formats | auto | ext-all-337-669 | pass |  |
| formats | auto | ext-all-340-amf | pass |  |
| formats | auto | ext-all-341-dmf | pass |  |
| formats | auto | ext-all-344-far | pass |  |
| formats | auto | ext-all-345-gdm | pass |  |
| formats | auto | ext-all-346-gym | pass |  |
| formats | auto | ext-all-347-imf | pass |  |
| formats | auto | ext-all-348-m15 | pass |  |
| formats | auto | ext-all-349-med | pass |  |
| formats | auto | ext-all-350-okt | pass |  |
| formats | auto | ext-all-351-sfx | pass |  |
| formats | auto | ext-all-352-stm | pass |  |
| formats | auto | ext-all-353-ult | pass |  |
| formats | auto | ext-all-363-dvf | allow_failure | Upstream FFmpeg/VLC lacks proprietary Sony DVF decoder |
| formats | auto | ext-all-366-mogg | pass |  |
| formats | auto | ext-all-367-msv | allow_failure | Upstream FFmpeg/VLC lacks proprietary Sony MSV decoder |
| formats | auto | f4v-h264-aac | pass |  |
| formats | auto | flac | pass |  |
| formats | auto | flv-h264-aac | pass |  |
| formats | auto | m2t-mpeg2-mp2 | pass |  |
| formats | auto | m2ts-h264-ac3 | pass |  |
| formats | auto | m2v-mpeg2 | pass |  |
| formats | auto | m3u-mp3 | pass |  |
| formats | auto | m4a-aac | pass |  |
| formats | auto | m4a-alac | pass |  |
| formats | auto | m4b-aac | pass |  |
| formats | auto | m4v-h264-aac | pass |  |
| formats | auto | mk3d-h264-aac | pass |  |
| formats | auto | mka-opus | pass |  |
| formats | auto | mka-truehd | pass |  |
| formats | auto | mkv-av1-opus | pass |  |
| formats | auto | mkv-hevc-10bit | pass |  |
| formats | auto | mkv-hevc-opus | pass |  |
| formats | auto | mmf | pass |  |
| formats | auto | mov-h264-aac | pass |  |
| formats | auto | mov-prores-pcm | pass |  |
| formats | auto | mp2 | pass |  |
| formats | auto | mp3 | pass |  |
| formats | auto | mp3-vbr | pass |  |
| formats | auto | mp4-h264-10bit | pass |  |
| formats | auto | mp4-h264-aac | pass |  |
| formats | auto | mp4-hevc-aac | pass |  |
| formats | auto | mpa | pass |  |
| formats | auto | mpe-mpeg2-mp2 | pass |  |
| formats | auto | mpg-mpeg2-mp2 | pass |  |
| formats | auto | mxf-mpeg2-pcm | pass |  |
| formats | auto | oga-flac | pass |  |
| formats | auto | ogg-flac | pass |  |
| formats | auto | ogg-opus | pass |  |
| formats | auto | ogg-vorbis | pass |  |
| formats | auto | ogv-vp8-opus | pass |  |
| formats | auto | opus | pass |  |
| formats | auto | pack-all-215-asf | pass |  |
| formats | auto | pack-all-216-rm | pass |  |
| formats | auto | pack-all-217-divx | pass |  |
| formats | auto | pack-all-218-xvid | pass |  |
| formats | auto | pack-all-220-qt | pass |  |
| formats | auto | pack-all-221-m2t | pass |  |
| formats | auto | pack-all-222-m2v | pass |  |
| formats | auto | pack-all-223-tp | pass |  |
| formats | auto | pack-all-228-wtv | pass |  |
| formats | auto | pack-all-229-mxf | pass |  |
| formats | auto | pack-all-230-dv | pass |  |
| formats | auto | pack-all-232-3g2 | pass |  |
| formats | auto | pack-all-233-amv | pass |  |
| formats | auto | pack-all-234-asx | pass |  |
| formats | auto | pack-all-235-f4v | pass |  |
| formats | auto | pack-all-237-mk3d | pass |  |
| formats | auto | pack-all-238-mpe | pass |  |
| formats | auto | pack-all-242-ogv | pass |  |
| formats | auto | pack-all-246-strm | pass |  |
| formats | auto | pack-all-247-alac | pass |  |
| formats | auto | pack-all-248-dsf | pass |  |
| formats | auto | pack-all-249-wv | pass |  |
| formats | auto | pack-all-250-mka | pass |  |
| formats | auto | pack-all-253-rf64 | pass |  |
| formats | auto | pack-all-254-ac3 | pass |  |
| formats | auto | pack-all-255-eac3 | pass |  |
| formats | auto | pack-all-256-ec3 | pass |  |
| formats | auto | pack-all-257-dts | pass |  |
| formats | auto | pack-all-258-mp2 | pass |  |
| formats | auto | pack-all-259-mpa | pass |  |
| formats | auto | pack-all-260-oga | pass |  |
| formats | auto | pack-all-261-aif | pass |  |
| formats | auto | pack-all-262-aifc | pass |  |
| formats | auto | pack-all-263-au | pass |  |
| formats | auto | pack-all-266-ra | allow_failure | android 已知未通过：did not start: PlaybackStatus.ended, position 0:00:00.020000, video null |
| formats | auto | pack-all-270-gsm | pass |  |
| formats | auto | pack-all-272-3gp | pass |  |
| formats | auto | pack-all-275-m4b | pass |  |
| formats | auto | pack-all-276-mod | pass |  |
| formats | auto | pack-all-286-mpg | pass |  |
| formats | auto | pack-all-287-avi | pass |  |
| formats | auto | pack-all-288-avi | pass |  |
| formats | auto | pack-all-289-mp4 | pass |  |
| formats | auto | pack-all-290-mp4 | pass |  |
| formats | auto | pack-all-291-mp4 | pass |  |
| formats | auto | pack-all-292-mp4 | pass |  |
| formats | auto | pack-all-293-webm | pass |  |
| formats | auto | pack-all-294-webm | pass |  |
| formats | auto | pack-all-295-webm | pass |  |
| formats | auto | pack-all-298-mp3 | pass |  |
| formats | auto | pack-all-299-m4a | pass |  |
| formats | auto | pack-all-300-flac | pass |  |
| formats | auto | pack-all-301-m4a | pass |  |
| formats | auto | pack-all-302-ogg | pass |  |
| formats | auto | pack-all-303-opus | pass |  |
| formats | auto | pack-all-307-thd | pass |  |
| formats | auto | pack-all-319-mp4 | pass |  |
| formats | auto | pack-all-322-mp4 | pass |  |
| formats | auto | pack-all-323-mp4 | pass |  |
| formats | auto | pack-all-324-mp4 | pass |  |
| formats | auto | pack-all-326-mp4 | pass |  |
| formats | auto | pack-all-331-mp4 | pass |  |
| formats | auto | pack-all-338-adx | pass |  |
| formats | auto | pack-all-360-ast | pass |  |
| formats | auto | pack-all-362-cue | pass |  |
| formats | auto | pack-all-365-mmf | pass |  |
| formats | auto | pack-all-369-pls | pass |  |
| formats | auto | pls-mp3 | pass |  |
| formats | auto | qt-h264-aac | pass |  |
| formats | auto | rf64-pcm | pass |  |
| formats | auto | rm-rv20-ac3 | pass |  |
| formats | auto | tp-h264-ac3 | pass |  |
| formats | auto | truehd | pass |  |
| formats | auto | ts-h264-aac | pass |  |
| formats | auto | tta | pass |  |
| formats | auto | vob-mpeg2-ac3 | pass |  |
| formats | auto | wav-pcm | pass |  |
| formats | auto | webm-av1-opus | pass |  |
| formats | auto | webm-vp8-opus | pass |  |
| formats | auto | webm-vp9-opus | pass |  |
| formats | auto | wma-wmav2 | pass |  |
| formats | auto | wmv-wmv2-wmav2 | pass |  |
| formats | auto | wtv-mpeg2-mp2 | pass |  |
| formats | auto | wv-wavpack | pass |  |
| formats | auto | xvid-mpeg4asp-mp3 | pass |  |
| iso | auto | iso-bluray-bdmv | pass |  |
| iso | auto | iso-dvd-video | pass |  |
| iso | auto | iso-kodi-3dlr-patterns | pass |  |
| public | auto | public-ffmpeg-fate-01-Untitled-partial-oma | pass |  |
| public | auto | public-ffmpeg-fate-102400samples_qt-lc-aac-m4a | pass |  |
| public | auto | public-ffmpeg-fate-2.0_32-bit_float-wv | pass |  |
| public | auto | public-ffmpeg-fate-4.75k-amr | pass |  |
| public | auto | public-ffmpeg-fate-Beethovens_9th-1_small-wma | pass |  |
| public | auto | public-ffmpeg-fate-C0023S01-mxf | pass |  |
| public | auto | public-ffmpeg-fate-Closedcaption_rollup-m2v | pass |  |
| public | auto | public-ffmpeg-fate-Enigma_Principles_of_Lust-part-flv | pass |  |
| public | auto | public-ffmpeg-fate-FLCL_Ending_My-short-wav | pass |  |
| public | auto | public-ffmpeg-fate-PVA_test-partial-pva | pass |  |
| public | auto | public-ffmpeg-fate-RA5.0_16kbps_voice_wideband-ra | pass |  |
| public | auto | public-ffmpeg-fate-RRSF49-short-webm | pass |  |
| public | auto | public-ffmpeg-fate-SA00040-vc1 | pass |  |
| public | auto | public-ffmpeg-fate-Today-nuv | pass |  |
| public | auto | public-ffmpeg-fate-Vertical400kbit.sorenson3-mov | pass |  |
| public | auto | public-ffmpeg-fate-achterba-vqf | pass |  |
| public | auto | public-ffmpeg-fate-al_sbr_ps_04_new-mp4 | pass |  |
| public | auto | public-ffmpeg-fate-atmos-thd | pass |  |
| public | auto | public-ffmpeg-fate-audio_id_ims_25fps-ts | allow_failure | Upstream FFmpeg/VLC lacks Dolby AC-4 decoder |
| public | auto | public-ffmpeg-fate-banjo_48_2_303-qoa | pass |  |
| public | auto | public-ffmpeg-fate-binkaudio_rdft-bik | pass |  |
| public | auto | public-ffmpeg-fate-bug821-2-asf | pass |  |
| public | auto | public-ffmpeg-fate-bush-aa | pass |  |
| public | auto | public-ffmpeg-fate-caf-pcm16-caf | pass |  |
| public | auto | public-ffmpeg-fate-cavs-mpg | pass |  |
| public | auto | public-ffmpeg-fate-csi_miami_5.1_256_spx_small-eac3 | pass |  |
| public | auto | public-ffmpeg-fate-ct_ending_cut-mov | pass |  |
| public | auto | public-ffmpeg-fate-demo11_02_partial-ast | pass |  |
| public | auto | public-ffmpeg-fate-dtsx_7.1.4_24bit-dts | pass |  |
| public | auto | public-ffmpeg-fate-empty_theora_packets-ogv | pass |  |
| public | auto | public-ffmpeg-fate-ergon-xwma | pass |  |
| public | auto | public-ffmpeg-fate-evrc-qcp | pass |  |
| public | auto | public-ffmpeg-fate-fli-engines-fli | pass |  |
| public | auto | public-ffmpeg-fate-fragmented-mp4 | pass |  |
| public | auto | public-ffmpeg-fate-frames_refs_short_signaling-ivf | pass |  |
| public | auto | public-ffmpeg-fate-h264small-ts | pass |  |
| public | auto | public-ffmpeg-fate-ilbc-lost-mov | pass |  |
| public | auto | public-ffmpeg-fate-inside-mp7-mpc | pass |  |
| public | auto | public-ffmpeg-fate-interlaced32x32-avi | pass |  |
| public | auto | public-ffmpeg-fate-law-and-order-partial-wtv | pass |  |
| public | auto | public-ffmpeg-fate-loz-mm-mikau-bcstm | pass |  |
| public | auto | public-ffmpeg-fate-lozswd_partial-brstm | pass |  |
| public | auto | public-ffmpeg-fate-luckynight-mac394b1-c2000-ape | pass |  |
| public | auto | public-ffmpeg-fate-luckynight-partial-shn | pass |  |
| public | auto | public-ffmpeg-fate-master_audio_2.0_24bit-wma | pass |  |
| public | auto | public-ffmpeg-fate-master_audio_7.1_24bit-dts | pass |  |
| public | auto | public-ffmpeg-fate-mc_sich_at3_105_small-wav | pass |  |
| public | auto | public-ffmpeg-fate-millers_crossing_4.0-ac3 | pass |  |
| public | auto | public-ffmpeg-fate-mpeg2_field_encoding-ts | pass |  |
| public | auto | public-ffmpeg-fate-mpegh_config_change_cicp_2_14_6_lc_baseline_compatible_32kbps-mp4 | allow_failure | Upstream FFmpeg/VLC lacks MPEG-H 3D Audio decoder |
| public | auto | public-ffmpeg-fate-packed_maindata.mp3-mp4 | pass |  |
| public | auto | public-ffmpeg-fate-potter512-400-partial-avi | pass |  |
| public | auto | public-ffmpeg-fate-ra_cook-rm | pass |  |
| public | auto | public-ffmpeg-fate-seed-6k60-awb | pass |  |
| public | auto | public-ffmpeg-fate-shakespr_partial-adp | pass |  |
| public | auto | public-ffmpeg-fate-sonateno14op27-2-cut-aa3 | pass |  |
| public | auto | public-ffmpeg-fate-spherical-mkv | pass |  |
| public | auto | public-ffmpeg-fate-streaming_CBR-7K-wma | pass |  |
| public | auto | public-ffmpeg-fate-test72x72-rmhd | pass |  |
| public | auto | public-ffmpeg-fate-test_000096-iamf | pass |  |
| public | auto | public-ffmpeg-fate-test_tones_small-aea | pass |  |
| public | auto | public-ffmpeg-fate-testvector12-mka | pass |  |
| public | auto | public-ffmpeg-fate-tos-ogg | pass |  |
| public | auto | public-ffmpeg-fate-vp31-avi | pass |  |
| public | auto | public-ffmpeg-fate-w64-pcm16-w64 | pass |  |
| public | auto | public-ffmpeg-fate-wetlogo-smk | pass |  |
| public | auto | public-ffmpeg-fate-witchblade-51kbps-nsv | pass |  |
| public | auto | public-ffmpeg-fate-wmv_drm-wmv | pass |  |
| public | auto | public-ffmpeg-samples-07011600-msv | allow_failure | Upstream FFmpeg/VLC lacks proprietary Sony MSV decoder |
| public | auto | public-ffmpeg-samples-REC01-act | pass |  |
| public | auto | public-ffmpeg-samples-SS2-dvr-ms | pass |  |
| public | auto | public-ffmpeg-samples-md_ogg-ogm | allow_failure | Fixture itself has a 17px green padding bar at the bottom edge |
| public | auto | public-ffmpeg-samples-s2short1-viv | allow_failure | Upstream FFmpeg/VLC lacks Vivo (.viv) decoder support |
| public | auto | public-ffmpeg-samples-taxis-dvf | allow_failure | Upstream FFmpeg/VLC lacks proprietary Sony DVF decoder |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_10bit_10M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_10bit_15M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_10bit_20M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_10bit_25M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_10bit_30M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_10bit_3M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_10bit_5M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_HDR10_10M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_HDR10_15M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_HDR10_20M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_HDR10_25M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_HDR10_30M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_HDR10_3M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AV1_HDR10_5M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AVC_10M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AVC_15M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AVC_20M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AVC_30M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AVC_3M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_AVC_5M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_DV_P5-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_DV_P8.1-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_DV_P8.4-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_10bit_10M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_10bit_15M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_10bit_20M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_10bit_30M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_10bit_3M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_10bit_5M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_8bit_10M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_8bit_15M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_8bit_20M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_8bit_25M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_8bit_30M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_8bit_3M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_8bit_5M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_HDR10_10M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_HDR10_15M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_HDR10_20M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_HDR10_30M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_HDR10_3M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_1080p_HEVC_HDR10_5M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_10bit_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_10bit_40M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_10bit_50M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_10bit_60M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_10bit_70M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_10bit_80M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_10bit_90M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_HDR10_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_HDR10_40M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_HDR10_50M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_HDR10_60M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_HDR10_70M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_HDR10_80M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AV1_HDR10_90M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_150M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_40M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_50M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_60M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_70M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_80M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_AVC_90M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_DV_P5-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_DV_P8.1-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_DV_P8.4-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_150M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_40M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_50M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_60M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_70M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_80M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_10bit_90M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_150M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_40M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_50M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_60M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_70M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_80M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_8bit_90M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_150M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_40M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_50M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_60M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_70M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_80M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_4K_HEVC_HDR10_90M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_AV1_10bit_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_AV1_HDR10_100M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_AVC_150M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_DV_P5-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_DV_P8.1-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_DV_P8.4-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_HEVC_10bit_150M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_HEVC_8bit_150M-mp4 | pass |  |
| public | auto | public-jellyfin-test-videos-Test_Jellyfin_8K_HEVC_HDR10_150M-mp4 | pass |  |
| public | auto | public-kodi-samples-305_24p-mp4 | pass |  |
| public | auto | public-kodi-samples-3D_LR_Pattern-mkv | pass |  |
| public | auto | public-kodi-samples-HDR10__Sample_Video-webm | pass |  |
| public | auto | public-libxmp-3d_foot-gdm | pass |  |
| public | auto | public-libxmp-4th_Symmetriad-it | pass |  |
| public | auto | public-libxmp-Crockett_s_theme-sfx | pass |  |
| public | auto | public-libxmp-FROZEN-dmf | pass |  |
| public | auto | public-libxmp-Gaffeltruck-mod | pass |  |
| public | auto | public-libxmp-Inertiaload-1-med | pass |  |
| public | auto | public-libxmp-Jarre-Like-med | pass |  |
| public | auto | public-libxmp-Yes-PartII-okt | pass |  |
| public | auto | public-libxmp-astaris-imf | pass |  |
| public | auto | public-libxmp-cybocult-ult | pass |  |
| public | auto | public-libxmp-fracture-stm | pass |  |
| public | auto | public-libxmp-ft2_delay_envelope_on-xm | pass |  |
| public | auto | public-libxmp-inside_out-s3m | pass |  |
| public | auto | public-libxmp-musicind-amf | pass |  |
| public | auto | public-libxmp-oxygene2-mod | pass |  |
| public | auto | public-libxmp-reverse_it-it | pass |  |
| public | auto | public-libxmp-s3m_sample_porta-s3m | pass |  |
| public | auto | public-libxmp-sonic_boom-669 | pass |  |
| public | auto | public-libxmp-stereo-xm | pass |  |
| public | auto | public-libxmp-thunddrm-far | pass |  |
| public | auto | public-matroska-test-files-test1-mkv | pass |  |
| public | auto | public-matroska-test-files-test2-mkv | pass |  |
| public | auto | public-matroska-test-files-test3-mkv | pass |  |
| public | auto | public-matroska-test-files-test4-mkv | pass |  |
| public | auto | public-matroska-test-files-test5-mkv | pass |  |
| public | auto | public-matroska-test-files-test6-mkv | pass |  |
| public | auto | public-matroska-test-files-test7-mkv | pass |  |
| public | auto | public-matroska-test-files-test8-mkv | pass |  |
| public | auto | public-pixeltools-cea708_dtv-mpg | pass |  |
| formats | auto | pack-all-274-aax | unverified | New original fixture; no android playback evidence yet |
| formats | auto | pack-all-336-sid | unverified | New original fixture; no android playback evidence yet |
| formats | auto | pack-all-342-dsm | unverified | New original fixture; no android playback evidence yet |
| formats | auto | pack-all-343-dsp | unverified | New original fixture; no android playback evidence yet |
| formats | auto | pack-all-354-uni | unverified | New original fixture; no android playback evidence yet |
| formats | auto | pack-all-364-hps | unverified | New original fixture; no android playback evidence yet |
| formats | auto | pack-all-356-ymf | unverified | New rare-audio implementation; no android playback evidence yet |
| formats | auto | pack-all-368-nmf | unverified | New rare-audio implementation; no android playback evidence yet |
| formats | auto | pack-all-274-aax-clear | unverified | New rare-audio implementation; no android playback evidence yet |
