Configuration UpdateEndpointConfig {

    Import-DscResource -ModuleName 'C:\Program Files\WindowsPowerShell\Modules\PSDscResources\2.12.0.0\PSDscResources.psd1' -Name Registry

    Node localhost {

        Registry WUServer {
            Key       = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
            ValueName = 'WUServer'
            ValueData = 'http://10.0.132.12:8530'
            ValueType = 'string'
            Ensure    = 'Present'
        }

        Registry WUStatusServer {
            Key       = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
            ValueName = 'WUStatusServer'
            ValueData = 'http://10.0.132.12:8530'
            ValueType = 'string'
            Ensure    = 'Present'
        }        

        Registry UseWUServer {
            Key       = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
            ValueName = 'UseWUServer'
            ValueData = 1
            ValueType = 'Dword'
            Ensure    = 'Present'
        }

        Registry AUOptions {
            Key       = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
            ValueName = 'AUOptions'
            ValueData = 3
            ValueType = 'Dword'
            Ensure    = 'Present'
        }

        Registry NoAutoUpdate {
            Key       = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
            ValueName = 'NoAutoUpdate'
            ValueData = 0
            ValueType = 'Dword'
            Ensure    = 'Present'
        }        

        Registry FallbackOrder {
            Key       = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Signature Updates'
            ValueName = 'FallbackOrder'
            ValueData = 'InternalDefinitionUpdateServer | MMPC'
            ValueType = 'string'
            Ensure    = 'Present'
        }
    }
}

UpdateEndpointConfig -OutputPath 'C:\DSC\Output'