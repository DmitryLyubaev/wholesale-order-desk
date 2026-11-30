object frmMain: TfrmMain
  Left = 0
  Top = 0
  Caption = 'Credit check'
  ClientHeight = 550
  ClientWidth = 640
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
  object lblProduct: TLabel
    Left = 16
    Top = 103
    Width = 44
    Height = 15
    Caption = 'Product'
  end
  object lblQuantity: TLabel
    Left = 380
    Top = 103
    Width = 21
    Height = 15
    Caption = 'Qty'
  end
  object lblBreaks: TLabel
    Left = 100
    Top = 128
    Width = 3
    Height = 15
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
    Top = 333
    Width = 61
    Height = 15
    Caption = 'Order total'
  end
  object lblAsOf: TLabel
    Left = 252
    Top = 333
    Width = 32
    Height = 15
    Caption = 'As of'
  end
  object lblInputError: TLabel
    Left = 100
    Top = 360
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
    Top = 400
    Width = 3
    Height = 15
  end
  object lblDecision: TLabel
    Left = 16
    Top = 425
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
    Top = 465
    Width = 608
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
  object cbProduct: TComboBox
    Left = 100
    Top = 100
    Width = 270
    Height = 23
    Style = csDropDownList
    TabOrder = 1
    OnChange = cbProductChange
  end
  object edQuantity: TEdit
    Left = 408
    Top = 100
    Width = 50
    Height = 23
    TabOrder = 2
  end
  object btnAddLine: TButton
    Left = 466
    Top = 99
    Width = 78
    Height = 25
    Caption = 'Add'
    TabOrder = 3
    OnClick = btnAddLineClick
  end
  object lvLines: TListView
    Left = 16
    Top = 154
    Width = 608
    Height = 130
    Columns = <
      item
        Caption = 'Product'
        Width = 205
      end
      item
        Alignment = taRightJustify
        Caption = 'Qty'
        Width = 45
      end
      item
        Alignment = taRightJustify
        Caption = 'Priced as'
        Width = 60
      end
      item
        Alignment = taRightJustify
        Caption = 'Unit'
        Width = 65
      end
      item
        Alignment = taRightJustify
        Caption = 'Break'
        Width = 50
      end
      item
        Alignment = taRightJustify
        Caption = 'Line'
        Width = 75
      end
      item
        Alignment = taRightJustify
        Caption = 'Alloc'
        Width = 50
      end
      item
        Alignment = taRightJustify
        Caption = 'Short'
        Width = 50
      end>
    ReadOnly = True
    RowSelect = True
    TabOrder = 4
    ViewStyle = vsReport
  end
  object btnRemoveLine: TButton
    Left = 16
    Top = 292
    Width = 100
    Height = 25
    Caption = 'Remove line'
    TabOrder = 5
    OnClick = btnRemoveLineClick
  end
  object edOrderTotal: TEdit
    Left = 100
    Top = 330
    Width = 140
    Height = 23
    TabOrder = 6
  end
  object btnCheck: TButton
    Left = 454
    Top = 329
    Width = 90
    Height = 25
    Caption = 'Check'
    Default = True
    TabOrder = 8
    OnClick = btnCheckClick
  end
  object dtAsOf: TDateTimePicker
    Left = 296
    Top = 330
    Width = 148
    Height = 23
    Date = 46000.000000000000000000
    Time = 46000.000000000000000000
    TabOrder = 7
    OnChange = dtAsOfChange
  end
end
