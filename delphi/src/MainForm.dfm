object frmMain: TfrmMain
  Left = 0
  Top = 0
  Caption = 'Credit check'
  ClientHeight = 320
  ClientWidth = 560
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -12
  Font.Name = 'Segoe UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnCreate = FormCreate
  PixelsPerInch = 96
  TextHeight = 15
  object lblCustomer: TLabel
    Left = 16
    Top = 19
    Width = 52
    Height = 15
    Caption = 'Customer'
  end
  object lblSummary: TLabel
    Left = 100
    Top = 52
    Width = 3
    Height = 15
  end
  object lblPending: TLabel
    Left = 100
    Top = 72
    Width = 3
    Height = 15
  end
  object lblOrderTotal: TLabel
    Left = 16
    Top = 103
    Width = 61
    Height = 15
    Caption = 'Order total'
  end
  object lblAsOf: TLabel
    Left = 356
    Top = 103
    Width = 32
    Height = 15
    Caption = 'As of'
  end
  object lblInputError: TLabel
    Left = 100
    Top = 130
    Width = 3
    Height = 15
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clRed
    Font.Height = -12
    Font.Name = 'Segoe UI'
    Font.Style = []
    ParentFont = False
  end
  object lblAvailable: TLabel
    Left = 16
    Top = 170
    Width = 3
    Height = 15
  end
  object lblDecision: TLabel
    Left = 16
    Top = 195
    Width = 4
    Height = 32
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clWindowText
    Font.Height = -27
    Font.Name = 'Segoe UI'
    Font.Style = [fsBold]
    ParentFont = False
  end
  object lblReason: TLabel
    Left = 16
    Top = 235
    Width = 528
    Height = 70
    AutoSize = False
    WordWrap = True
  end
  object cbCustomer: TComboBox
    Left = 100
    Top = 16
    Width = 444
    Height = 23
    Style = csDropDownList
    TabOrder = 0
    OnChange = cbCustomerChange
  end
  object edOrderTotal: TEdit
    Left = 100
    Top = 100
    Width = 140
    Height = 23
    TabOrder = 1
  end
  object btnCheck: TButton
    Left = 252
    Top = 99
    Width = 90
    Height = 25
    Caption = 'Check'
    Default = True
    TabOrder = 3
    OnClick = btnCheckClick
  end
  object dtAsOf: TDateTimePicker
    Left = 396
    Top = 100
    Width = 148
    Height = 23
    Date = 46000.000000000000000000
    Time = 46000.000000000000000000
    TabOrder = 2
    OnChange = dtAsOfChange
  end
end
