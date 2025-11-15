;-----------------------------------------------------------
; PS/2 Keyboard Conversion Adapter for Nintendo Gamecube
; Ver.1.5
; (c)2003 Satsuki Minato
; http://www.tieste.com/
; 
; 1.1	ポート変更
; 1.2	バッファオーバーフロー時のリセットを無効
;	WDT追加
; 1.3	再接続時に認識しなくなるバグのFIX(WDT周期延長)
;	送信1セットの間はKBを受け付けないように変更(リピートバグ緩和)
; 1.3a	バッファを3に減少
;	タイマ割り込みでキーボード入力を制限
; 1.4 (07/04/2003)
;	1秒ウェイトルーチンを1から書き直し(著作権対策)
; 1.5 (07/07/2003)
;	バッファを4に増やしたけど3でもよさげ
;	ウェイトルーチンを一時的に解除(あったほうが無難)
;	ブレークコードを受信して、その次のキーコードがバッファ内に無かった
;	場合に、ブレークフラグを落とし忘れていたバグを修正
;	(キーを複数同時に押すと、入力を受け付けなくなっていた)
;-----------------------------------------------------------

.include "2313def.inc"
.include "keytable.inc"



;レジスタ設定
;即値代入不可
;			= R0		;Zレジスタアクセス用
.def	gc_code1	= R1		;GCへの送信キーコード1
.def	gc_code2	= R2		;GCへの送信キーコード2
.def	gc_code3	= R3		;GCへの送信キーコード3
.def	gc_code4	= R4		;GCへの送信キーコード4(内部バッファ)
;.def	gc_code5	= R5		;GCへの送信キーコード5(内部バッファ)
;.def	gc_code6	= R6		;GCへの送信キーコード6(内部バッファ)
;.def	gc_code7	= R7		;GCへの送信キーコード7(内部バッファ)
;.def	gc_code8	= R8		;GCへの送信キーコード8(内部バッファ)
.def	zero		= R9		;ゼロレジスタ
.def	gc_parity	= R10		;パリティ
.def	gc_cnt16	= R11		;カウンタ
;			= R12
;			= R13
;			= R14
;			= R15		;割り込み時のSREGレジスタ待避用

;即値代入可
.def	tmp_m		= R16		;メインの作業レジスタ
.def	tmp_i		= R17		;割り込み用作業レジスタ
.def	kb_code		= R18		;KBからの受信キーコード格納レジスタ
.def	kb_cnt		= R19		;KB受信カウンタ
.def	kb_stat		= R20		;KBステータスレジスタ
					;bit0
					;bit1 タイマ割り込みによるKB出力完了待ちフラグ
					;bit2 ブレークコードON
					;bit3 拡張コード0 ON
					;bit4
					;bit5
					;bit6
					;bit7
.def	gc_bytecnt	= R21		;GC送受信Byteカウンタ
.def	gc_bitcnt	= R22		;GC送受信bitカウンタ
.def	gc_stat		= R23		;GCステータスレジスタ
					;bit0
					;bit1
					;bit2
					;bit3 通常時の送信回数
					;bit4 ストップビット要求
					;bit5 送信中にKB_CLKをLにするフラグ
					;bit6 
					;bit7 
.def	gc_senddata	= R24		;GCへの送信データ格納
;			= R25
;			= R26		;XL(なるべく使わない)
;			= R27		;XH(なるべく使わない)
;			= R28		;YL(なるべく使わない)
;			= R29		;YH(なるべく使わない)
;ZL			= R30		;キーテーブル参照用
;ZH			= R31		;キーテーブル参照用



;定数
;ポート
.equ	KB_DATA		= 3		;PortB 3pin
.equ	KB_CLK		= 3		;PortD 3pin
.equ	GC_DATA		= 2		;PortD 2pin

;レジスタ
.equ	KB_WAIT		= 1
.equ	KB_BRK		= 2
.equ	KB_EXT_0	= 3

.equ	GC_CODE		= 3
.equ	GC_STOP_ON	= 4
.equ	GC_KB_CLK_L	= 5

.equ	GC_LANG		= 0x20		;日本語
;.equ	GC_LANG		= 0x28		;英語

.equ	TIMER_CNT	= 128

;デバッグ用シリアル出力
.equ	BPS		= 27		;10MHz/115200bps
.equ	MOSI		= 5
.equ	MISO		= 6



;ベクタテーブル
.cseg
.org	0
	rjmp	RESET			;Reset
	rjmp	GC_INT			;INT_0
	rjmp	KB_INT			;INT_1
	rjmp	dummy			;Tmr/Cnt1 Cap1
	rjmp	dummy			;Tmr/Cnt1 Comp1
	rjmp	dummy			;Tmr/Cnt1 Of1
	rjmp	TIMER0			;Tmr/Cnt0 Of0
	rjmp	dummy			;UART RX
	rjmp	dummy			;UART UDRE
	rjmp	dummy			;UART TX
	rjmp	dummy			;Ana comp

dummy:
	reti



;-----------------------------
;初期化
;-----------------------------
RESET:
	ldi	tmp_m, low(RAMEND)		;スタックポインタ設定
	out	SPL, tmp_m
	
	ldi	tmp_m, 0b11100111		;B3(KB_DATA)を入力に設定(B4はHi-Zにするため入力設定)
	out	DDRB, tmp_m
	ldi	tmp_m, 0b00000000		;プルアップは無し
	out	PORTB, tmp_m
	
	ldi	tmp_m, 0b01111011		;D2(GC_DATA)を入力に設定
	out	DDRD, tmp_m
	ldi	tmp_m, 0b00000000		;プルアップは無し
	out	PORTD, tmp_m
	
	ldi	tmp_m, (1<<ISC01) + (1<<ISC11)	;INT1, INT2共に立ち下がりで割り込み発生
	out	MCUCR, tmp_m
	
;	rcall	Wait_Loop			;起動直後の安定待ち
;	rcall	Wait_Loop
;	rcall	Wait_Loop
;	rcall	Wait_Loop
;	rcall	Wait_Loop
;	rcall	Wait_Loop
;	rcall	Wait_Loop
;	rcall	Wait_Loop
;	rcall	Wait_Loop
;	rcall	Wait_Loop
	
;	ldi	tmp_m, 0b01111011		;D2(GC_DATA)を入力に設定
;	out	DDRD, tmp_m
	
	clr	gc_code1
	clr	gc_code2
	clr	gc_code3
	clr	gc_code4

	clr	zero
	clr	gc_parity
	clr	gc_cnt16
	clr	kb_code
	clr	kb_cnt
	clr	kb_stat
	clr	gc_bytecnt
	clr	gc_bitcnt
	clr	gc_stat
	clr	gc_senddata




;-----------------------------
;GC信号の先頭を見つける
;-----------------------------
;GCの信号1bitは約4us, 10MHzの1clkは0.1us
;40clkの間Hなら次の立ち下がりがデータの先頭
;1+5+5+5+5+5+5+5+4=40、8回以上ループすればOK

GC_SYNC_0_0:				;まずデータが出ている部分を見つける
	sbis	PIND, GC_DATA			;入力が1でスキップ
	rjmp	GC_SYNC_0_1			;入力が0になったらループ開始
	rjmp	GC_SYNC_0_0			;入力が0になるまで繰り返す

GC_SYNC_0_1:				;データの先頭を探す
	ldi	gc_bitcnt, 9			;1	カウント数をセット

GC_SYNC_0_2:
	sbis	PIND, GC_DATA			;1/2	入力が1でスキップ
	rjmp	GC_SYNC_0_1			;2	入力が0でジャンプ
	dec	gc_bitcnt			;1	デクリメント
	breq	GC_SYNC_0_3			;2/1	0ならジャンプ
	rjmp	GC_SYNC_0_2			;2	引き続き入力を調べる

GC_SYNC_0_3:				;割り込み準備
	ldi	tmp_m, (1<<INTF0)		;INT0の割り込み要因をクリア
	out	GIFR, tmp_m
	ldi	tmp_m,(1<<INT0)			;INT0の割り込みマスクを解除
	out	GIMSK, tmp_m
	
	clr	kb_cnt
	
	ldi	tmp_m, TIMER_CNT		;タイマカウンタは128
	out	TCNT0, tmp_m
	ldi	tmp_m, 0b00000101		;動作クロックは1/1024
	out	TCCR0, tmp_m
	ldi	tmp_m, (1<<TOV0)		;タイマの割り込み要求フラグをクリア
	out	TIMSK, tmp_m
	
	sei					;割り込み許可
	
	wdr					;WDTリセット
	ldi	tmp_m, 0b00001011		;WDT開始、周期は011(約120ms)
	out	WDTCR, tmp_m
	



;-----------------------------
;メイン処理
;-----------------------------

MAIN:
	nop
	rjmp	MAIN
	
	
	
;-----------------------------
;Keyboardのコード取得
;-----------------------------
KB_INT:					;共通の処理
	push	tmp_i				;2 
	in	R15, SREG			;1 SREGレジスタを待避する
	
	inc	kb_cnt
	
	cpi	kb_cnt, 10			;比較
	brsh	KB_INT_10_11			;10以上で分岐
	
KB_INT_1_9:				;スタートビットとデータ(スタートビットは消える)
	lsr	kb_code				;右1bitシフトして7bit目を空ける
	sbic	PINB, KB_DATA			;入力が0ならスキップ
	sbr	kb_code, 0x80			;7bit目をセット
	rjmp	KB_INT_END
	
KB_INT_10_11:				;パリティ、ストップビット
	cpi	kb_cnt, 11			;比較
	breq	KB_INT_11			;一致でジャンプ
	rjmp	KB_INT_END
	
KB_INT_11:				;ストップビット
	cpi	kb_code, 0xF0			;ブレークコードならジャンプ
	breq	KB_INT_11_BRK
	
	cpi	kb_code, 0xE0			;拡張コード0ならジャンプ
	breq	KB_INT_11_EXT_0
	
	cpi	kb_code, 0xE1			;拡張コード1なら終了
	breq	KB_INT_END_11
	
	cpi	kb_code, 0xAA			;BAT終了コードなら終了
	breq	KB_INT_END_11
	
	rjmp	KEY_CODE_GET			;それ以外はキーコード取得
	
KB_INT_11_EXT_0:			;拡張コード受信処理
	sbr	kb_stat, (1<<KB_EXT_0)		;拡張コード0 ビットをセット
	rjmp	KB_INT_END_11
	
KB_INT_11_BRK:				;ブレークコード受信処理
	sbr	kb_stat, (1<<KB_BRK)		;ブレークビットセット
	
KB_INT_END_11:
	clr	kb_cnt

	sbrs	kb_stat, KB_WAIT		;KB処理完了待ちフラグが1でスキップ
	rjmp	KB_INT_END
	
	cbr	kb_stat, (1<<KB_WAIT)		;受信完了待ちフラグをクリア
	
	ldi	tmp_m,(1<<INT0)			;INT1の割り込みをマスク(INT0のみマスクを解除)
	out	GIMSK, tmp_m
	
	sbis	PIND, kb_clk			;入力がHになるまでループ
	rjmp	PC - 1
	
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop

	ldi	tmp_i, 0b01111011		;D3(KB_CLK)を出力に設定(D2のみ入力に設定)
	out	DDRD, tmp_i
	
KB_INT_END:
	out	SREG, R15
	pop	tmp_i
	reti



;-----------------------------
;キーコード設定
;-----------------------------
KEY_CODE_GET:				;キーコードテーブル参照
	ldi	ZH, high(KeyTable)		;変換テーブル上位アドレス
	ldi	ZL, low(KeyTable)		;変換テーブル下位アドレス
	add	ZL, kb_code			;先頭からどれだけ先か
	adc	ZH, zero			;キャリーを含めて加算
	clc					;キャリーフラグをクリア
	rol	ZL				;左1bitシフトで2倍(ワードアドレス)
	rol	ZH				;同じ
	sbrc	kb_stat, KB_EXT_0		;拡張コード0が0でスキップ
	ori	ZL, 0x01			;上位バイトアクセス
	lpm					;テーブルの値をR0に取得
	mov	kb_code, R0			;コピー
	cbr	kb_stat, (1<<KB_EXT_0)		;拡張コード0のフラグクリア
	
KEY_CODE_GET_1:
	sbrc	kb_stat, KB_BRK			;ブレークフラグが0でスキップ
	rjmp	KEY_CODE_CLR
	
KEY_CODE_SET:
	cp	kb_code, zero			;引いた値が0か
	breq	KEY_CODE_END			;一致で終了
	cp	gc_code1, kb_code
	breq	KEY_CODE_END
	cp	gc_code2, kb_code
	breq	KEY_CODE_END
	cp	gc_code3, kb_code
	breq	KEY_CODE_END
	cp	gc_code4, kb_code
	breq	KEY_CODE_END
	
	cp	gc_code1, zero
	breq	KEY_CODE_SET_0
	cp	gc_code2, zero
	breq	KEY_CODE_SET_1
	cp	gc_code3, zero
	breq	KEY_CODE_SET_2
	cp	gc_code4, zero
	breq	KEY_CODE_SET_3
	
	rjmp	KEY_CODE_END
	
KEY_CODE_SET_0:
	mov	gc_code1, kb_code
	rjmp	KEY_CODE_END
	
KEY_CODE_SET_1:
	mov	gc_code2, kb_code
	rjmp	KEY_CODE_END
	
KEY_CODE_SET_2:
	mov	gc_code3, kb_code
	rjmp	KEY_CODE_END
	
KEY_CODE_SET_3:
	mov	gc_code4, kb_code
	rjmp	KEY_CODE_END
	
KEY_CODE_CLR:
	cp	kb_code, zero			;引いた値が0か
	breq	KEY_CODE_END			;一致で終了
	cp	gc_code1, kb_code
	breq	KEY_CODE_CLR_0
	cp	gc_code2, kb_code
	breq	KEY_CODE_CLR_1
	cp	gc_code3, kb_code
	breq	KEY_CODE_CLR_2
	cp	gc_code4, kb_code
	breq	KEY_CODE_CLR_3
	
	rjmp	KEY_CODE_CLR_END
	
KEY_CODE_CLR_0:
	mov	gc_code1, gc_code2
	
KEY_CODE_CLR_1:
	mov	gc_code2, gc_code3
	
KEY_CODE_CLR_2:
;	clr	gc_code3
	mov	gc_code3, gc_code4

KEY_CODE_CLR_3:
	;mov	gc_code2, gc_code3
	clr	gc_code4

KEY_CODE_CLR_END:
	cbr	kb_stat, (1<<KB_BRK)
	
KEY_CODE_END:
	rjmp	KB_INT_END_11



;-----------------------------
;GCからの割り込み
;-----------------------------
GC_INT:					;共通の処理
	;7clk
	push	tmp_i				;2 
	in	R15, SREG			;1 SREGレジスタを待避する
	
	wdr					;1 WDTリセット
	
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop

GC_INT_1:
	;22clk
	cpi	gc_bitcnt, 8			;8bit取得しているか(今回9bit目か)
	breq	GC_INT_STOP_8			;一致でジャンプ
	cpi	gc_bitcnt, 24			;24bit取得しているか(今回25bit目か)
	breq	GC_INT_STOP_24			;一致でジャンプ

GC_INT_2:
	;19clk
	inc	gc_bitcnt			;インクリメント
	rjmp	GC_INT_END			;終了処理

GC_INT_STOP_8:
	;25clk
	nop
	nop
	sbic	PIND, GC_DATA			;入力がLでスキップ
	rjmp	GC_SYNC_0			;Hなら同期処理
	rjmp	GC_INT_2			;Lなら終了処理

GC_INT_STOP_24:
	;27clk
	sbic	PIND, GC_DATA			;入力がLでスキップ
	rjmp	GC_CODE_0			;Hならキーコード送信処理
	rjmp	GC_INT_END			;Lならエラーとして抜ける



GC_SYNC_0:				;同期応答処理開始
	;23clk
	nop
	ldi	gc_bytecnt, 3			;1 送信バイト数をセット

GC_SYNC_1:				;送信データ設定
	;25clk
	ldi	gc_senddata, 0x08		;1 初回データをセット

GC_SYNC_2:
	;26clk
	ldi	gc_bitcnt, 8			;1 カウンタセット
	nop					;時間調整
	nop
	nop
	nop
	nop

GC_SYNC_3:
	;9回目の立ち下がりから39CLK経過
	;GCへの送信から-1clk
	sbi	DDRD, GC_DATA			;2 Lに落とす(出力に設定)
	sbrc	gc_stat, GC_STOP_ON		;2/1 ストップビット要求なしでスキップ
	rjmp	GC_SYNC_HIGH_5			;2 ジャンプ
	lsl	gc_senddata			;1 左シフトでキャリー取得
	brcs	GC_SYNC_HIGH_7			;2/1 キャリーありでH出力処理

GC_SYNC_LOW_6:
	;5clk
	dec	gc_bitcnt			;1 デクリメント
	brne	GC_SYNC_LOW_9			;2/1 8bit目以外ならジャンプ

GC_SYNC_LOW_BIT8:				;次の1Byteを読んでおく
	;7clk
	dec	gc_bytecnt			;1 デクリメント
	breq	GC_SYNC_LOW_11			;2/1 結果が0ならジャンプ
	cpi	gc_bytecnt, 1
	breq	GC_SYNC_LOW_BIT8_1

GC_SYNC_LOW_BIT8_2:
	;11clk
	ldi	gc_senddata, GC_LANG		;1 言語設定
	nop
	rjmp	GC_SYNC_LOW_16			;2 ジャンプ

GC_SYNC_LOW_BIT8_1:
	;12clk
	clr	gc_senddata			;1 0x00をセット
	rjmp	GC_SYNC_LOW_16			;2

GC_SYNC_LOW_9:
	;8clk
	nop
	nop

GC_SYNC_LOW_11:
	;10clk
	nop

GC_SYNC_LOW_12:
	;11clk
	nop
	nop
	nop
	nop

GC_SYNC_LOW_16:
	;15clk
	cpse	gc_bitcnt, zero			;2/1 一致でスキップ
	rjmp	GC_SYNC_LOW_19			;2 ジャンプ
	cpse	gc_bytecnt, zero		;2/1 一致でスキップ
	rjmp	GC_SYNC_LOW_21_SET		;2
	sbr	gc_stat, (1<<GC_STOP_ON)	;1 ストップビット要求フラグセット
	rjmp	GC_SYNC_LOW_23			;2

GC_SYNC_LOW_21_SET:
	;20clk
	ldi	gc_bitcnt, 8
	nop
	rjmp	GC_SYNC_LOW_25

GC_SYNC_LOW_19:
	;18clk
	nop
	nop
	nop
	nop

GC_SYNC_LOW_23:
	;22clk
	nop
	nop

GC_SYNC_LOW_25:
	;24clk
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop				;微調整
	nop				;微調整

GC_SYNC_LOW_32:
	;31clk
	cbi	DDRD, GC_DATA		;2 Hに吊る(入力に設定)
	nop
	nop
	nop
	nop

GC_SYNC_LOW_38:
	;37clk
	rjmp	GC_SYNC_3			;2 ジャンプ



GC_SYNC_HIGH_5:
	;4clk
	nop
	nop

GC_SYNC_HIGH_7:
	;6clk
	dec	gc_bitcnt			;1 デクリメント
	nop
	nop
	nop
	nop
	
GC_SYNC_HIGH_12:
	;11clk
	cbi	DDRD, GC_DATA		;2 Hに吊る(入力に設定)
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop				;微調整
	nop				;微調整

GC_SYNC_HIGH_32:
	;31clk
	nop
	nop
	nop
	nop
	sbrs	gc_stat, GC_STOP_ON		;2/1 ストップビットがセットでスキップ

GC_SYNC_HIGH_37:
	;36clk
	rjmp	GC_SYNC_3			;最初に戻る

GC_SYNC_END_0:
	;37clk
	cbr	gc_stat, (1<<GC_STOP_ON)	;ストップビットフラグをクリア
	clr	gc_bitcnt
	clr	gc_bytecnt
	
	ldi	tmp_i, 0b01110011		;元に戻す
;	ldi	tmp_i, 0b01111011		;ポートDのD2を入力に設定
	out	DDRD, tmp_i
	ldi	tmp_i, (1<<INTF0)		;割り込み要因をクリア
	out	GIFR, tmp_i
	
	rjmp	GC_INT_END			;ジャンプ



GC_CODE_0:				;送信準備
	;23CLK経過
	ldi	gc_bytecnt, 8			;1 送信バイト数をセット

GC_CODE_1:
	;24CLK経過
	mov	gc_senddata, gc_cnt16		;初回データをセット

GC_CODE_2:
	;25CLK経過
	ldi	gc_bitcnt, 8			;送信ビット数をセット
	nop
	nop
	nop
	nop
	nop
	nop

GC_CODE_3:
	;25回目の立ち下がりから39CLK経過
	;GCへの送信から-1clk経過
	sbi	DDRD, GC_DATA			;2 Lに落とす(出力に設定)
	sbrc	gc_stat, GC_STOP_ON		;2/1 ストップビット要求なしでスキップ
	rjmp	GC_CODE_HIGH_4			;2 ストップビット出力
	lsl	gc_senddata			;1 左シフトでキャリー取得
	brcc	GC_CODE_LOW_6			;2/1 キャリー有りでH出力
	rjmp	GC_CODE_HIGH_7

GC_CODE_LOW_6:
	;5clk
	dec	gc_bitcnt			;1 デクリメント
	brne	GC_CODE_LOW_9			;2/1 8bit目以外ならジャンプ
	
GC_CODE_LOW_BIT8:				;次の1Byteを読んでおく
	;7clk
	dec	gc_bytecnt			;1 デクリメント
	breq	GC_CODE_LOW_11			;2/1 0でジャンプ
	cpi	gc_bytecnt, 1			;1 比較
	breq	GC_CODE_LOW_BIT8_1		;2/1 一致でジャンプ
	cpi	gc_bytecnt, 2			;1 比較
	breq	GC_CODE_LOW_BIT8_2		;2/1 一致でジャンプ
	cpi	gc_bytecnt, 5			;1 比較
	brsh	GC_CODE_LOW_BIT8_5_7		;2/1 一致でジャンプ
	cpi	gc_bytecnt, 3			;1 比較
	breq	GC_CODE_LOW_BIT8_3		;2/1 一致でジャンプ

GC_CODE_LOW_BIT8_4:
	;17clk
	mov	gc_senddata, gc_code1		;1 キーコード1をセット
	nop
	rjmp	GC_CODE_LOW_22			;2 ジャンプ

GC_CODE_LOW_BIT8_3:
	;18clk
	mov	gc_senddata, gc_code2		;1 キーコード2をセット
	rjmp	GC_CODE_LOW_22			;2 ジャンプ

GC_CODE_LOW_BIT8_2:
	;14clk
	mov	gc_senddata, gc_code3		;1 キーコード3をセット
	nop
	nop
	nop
	nop
	rjmp	GC_CODE_LOW_22			;2 ジャンプ

GC_CODE_LOW_BIT8_1:
	;12clk
	clr	gc_parity			;1 パリティ生成
	eor	gc_parity, gc_cnt16		;1 カウント
	eor	gc_parity, gc_code1		;1 キーコード1
	eor	gc_parity, gc_code2		;1 キーコード2
	eor	gc_parity, gc_code3		;1 キーコード3
	mov	gc_senddata, gc_parity		;1 パリティをセット
	nop
	rjmp	GC_CODE_LOW_22			;2 ジャンプ

GC_CODE_LOW_BIT8_5_7:
	;16clk
	clr	gc_senddata			;1 送信データは0x00
	nop
	nop
	rjmp	GC_CODE_LOW_24			;2 ジャンプ

GC_CODE_LOW_9:
	nop
	nop

GC_CODE_LOW_11:
	nop
	nop

GC_CODE_LOW_13:
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop

GC_CODE_LOW_22:
	nop
	nop

GC_CODE_LOW_24:
	cpse	gc_bitcnt, zero			;2/1 一致でスキップ
	rjmp	GC_CODE_LOW_27			;2 ジャンプ
	cpse	gc_bytecnt, zero		;2/1 一致でスキップ
	rjmp	GC_CODE_LOW_29_SET		;2
	sbr	gc_stat, (1<<GC_STOP_ON)	;1 ストップビット要求フラグセット
	rjmp	GC_CODE_LOW_31			;2

GC_CODE_LOW_29_SET:
	ldi	gc_bitcnt, 8
	rjmp	GC_CODE_LOW_32

GC_CODE_LOW_27:
	nop
	nop
	nop
	nop

GC_CODE_LOW_31:
	nop

GC_CODE_LOW_32:
	cbi	DDRD, GC_DATA			;2 Hに吊る(入力に設定)
	nop
	nop
	nop
	nop
	nop

GC_CODE_LOW_39:
	rjmp	GC_CODE_3			;2 ジャンプ



GC_CODE_HIGH_4:					;ストップビットでここにくる
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	cbi	DDRD, GC_DATA			;2 Hに吊る(入力に設定)
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	rjmp	GC_CODE_END_0

GC_CODE_HIGH_7:					;通常はここに来る
	nop
	nop
	nop
	nop
	nop
	
GC_CODE_HIGH_12:
	cbi	DDRD, GC_DATA			;2 Hに吊る(入力に設定)
	
GC_CODE_HIGH_14:
	dec	gc_bitcnt			;1 デクリメント
	brne	GC_CODE_HIGH_17			;2/1 8bit目以外ならジャンプ

GC_CODE_HIGH_BIT8:				;次の1Byteを読んでおく
	;15clk
	dec	gc_bytecnt			;1 デクリメント
	breq	GC_CODE_HIGH_19
	cpi	gc_bytecnt, 1
	breq	GC_CODE_HIGH_BIT8_1
	cpi	gc_bytecnt, 5
	brsh	GC_CODE_HIGH_BIT8_5_7
	cpi	gc_bytecnt, 2
	breq	GC_CODE_HIGH_BIT8_2
	cpi	gc_bytecnt, 3
	breq	GC_CODE_HIGH_BIT8_3

GC_CODE_HIGH_BIT8_4:
	;25clk
	mov	gc_senddata, gc_code1
	nop
	rjmp	GC_CODE_HIGH_30			;2 ジャンプ

GC_CODE_HIGH_BIT8_3:
	;26clk
	mov	gc_senddata, gc_code2
	rjmp	GC_CODE_HIGH_30			;2 ジャンプ

GC_CODE_HIGH_BIT8_2:
	;24clk
	mov	gc_senddata, gc_code3
	nop
	nop
	rjmp	GC_CODE_HIGH_30			;2 ジャンプ

GC_CODE_HIGH_BIT8_1:
	;20clk
	clr	gc_parity
	eor	gc_parity, gc_cnt16
	eor	gc_parity, gc_code1
	eor	gc_parity, gc_code2
	eor	gc_parity, gc_code3
	mov	gc_senddata, gc_parity
	nop
	rjmp	GC_CODE_HIGH_30			;2 ジャンプ

GC_CODE_HIGH_BIT8_5_7:
	;22clk
	clr	gc_senddata
	nop
	nop
	nop
	nop
	rjmp	GC_CODE_HIGH_30			;2 ジャンプ

GC_CODE_HIGH_17:
	nop
	nop

GC_CODE_HIGH_19:
	nop
	nop

GC_CODE_HIGH_21:
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop

GC_CODE_HIGH_30:
	cpse	gc_bitcnt, zero			;2/1 一致でスキップ
	rjmp	GC_CODE_HIGH_33			;2 ジャンプ
	cpse	gc_bytecnt, zero		;2/1 一致でスキップ
	rjmp	GC_CODE_HIGH_35_SET		;2
	sbr	gc_stat, (1<<GC_STOP_ON)	;1 ストップビット要求フラグセット
	nop
	rjmp	GC_CODE_HIGH_38			;2

GC_CODE_HIGH_35_SET:
	ldi	gc_bitcnt, 8
	rjmp	GC_CODE_HIGH_38

GC_CODE_HIGH_33:
	nop
	nop
	nop
	nop
	nop

GC_CODE_HIGH_38:
	rjmp	GC_CODE_3			;最初に戻る

GC_CODE_END_0:
	cbr	gc_stat, (1<<GC_STOP_ON)	;フラグをクリア
	clr	gc_bitcnt
	clr	gc_bytecnt
	
	inc	gc_cnt16			;送信データ用のカウンタをインクリメント
	ldi	tmp_i, 0x0f			;16で割った余りを出す
	and	gc_cnt16, tmp_i
	
	sbrc	gc_stat, GC_CODE		;今回が1回目のコード送信ならスキップ
	rjmp	GC_CODE_END_1			;ジャンプ
	
	
	
	sbr	gc_stat, (1<<GC_CODE)		;コード送信1回目完了
	
	ldi	tmp_i, TIMER_CNT		;タイマカウンタは128
	out	TCNT0, tmp_i
	
	ldi	tmp_i, (1<<INTF0) + (1<<INTF1)	;割り込み要因をクリア
	out	GIFR, tmp_i
	
	ldi	tmp_i,(1<<INT0) + (1<<INT1)	;INT1の割り込みマスクを解除
	out	GIMSK, tmp_i
	
	ldi	tmp_i, 0b01110011		;GC_DATAとKB_CLKを入力に設定
	out	DDRD, tmp_i
	
	ldi	tmp_i, (1<<INTF0) + (1<<INTF1)	;割り込み要因をクリア
	out	GIFR, tmp_i
	
	rjmp	GC_INT_END
	
GC_CODE_END_1:
	cbr	gc_stat, (1<<GC_CODE)		;コード送信2回目完了
	
	ldi	tmp_i, (1<<INTF0)		;割り込み要因をクリア
	out	GIFR, tmp_i
	
	ldi	tmp_i,(1<<INT0)			;INT1の割り込みをマスク
	out	GIMSK, tmp_i
	
	ldi	tmp_i, 0b01111011		;GCを入力に設定
	out	DDRD, tmp_i

	ldi	tmp_i, (1<<INTF0)		;割り込み要因をクリア
	out	GIFR, tmp_i
	
GC_INT_END:
	out	SREG, R15
	pop	tmp_i
	reti



;-----------------------------
;タイマ処理
;-----------------------------

TIMER0:
	push	tmp_i
	in	R15, SREG
	
	cp	kb_cnt, zero			;0と比較
	brne	TIMER0_KB_WAIT			;kb_cntが0以外の場合にジャンプ
	
TIMER0_KB_CLK_L:
	ldi	tmp_i, (1<<INTF0) + (1<<INTF1)	;割り込み要因をクリア
	out	GIFR, tmp_i
	
	ldi	tmp_i,(1<<INT0)			;INT1の割り込みをマスク(INT0のみマスクを解除)
	out	GIMSK, tmp_i
	
	ldi	tmp_i, 0b01111011		;D3(KB_CLK)を出力に設定
	out	DDRD, tmp_i
	
	ldi	tmp_i, (1<<INTF1) + (1<<INTF1)	;INT1の割り込み要因をクリア
	out	GIFR, tmp_i
	
	clr	kb_cnt
	rjmp	TIMER0_END
	
TIMER0_KB_WAIT:
	sbr	kb_stat, (1<<KB_WAIT)		;受信完了待ちフラグを立てる
	
TIMER0_END:
	ldi	tmp_i, TIMER_CNT		;タイマをリセット
	out	TCNT0, tmp_i
	
	out	SREG, R15
	pop	tmp_i
	reti



;-----------------------------
;ウェイト
;-----------------------------

Wait_Loop:
	ldi	R16, 100
	ldi	R17, 100
	ldi	R18, 100
	
Wait_1us:
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	dec	R16
	brne	Wait_1us

Wait_100us:
	ldi	R16, 83
	dec	R17
	brne	Wait_1us
	
Wait_10ms:
	ldi	R17, 10
	dec	R18
	brne	Wait_1us
	
	ret

